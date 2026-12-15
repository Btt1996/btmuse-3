import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';
import 'package:btmu/core/errors/app_failure.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/utilities/sha256_helper.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/features/videos/video_formats.dart';

/// Explicit result of a video import, mirroring the audio library's
/// import result: a duplicate is a reportable outcome, never a
/// silent skip and never a fake success.
sealed class VideoImportResult {
  const VideoImportResult();
}

/// The file was new and is now stored in the video room.
class VideoImported extends VideoImportResult {
  final VideoItem video;
  const VideoImported(this.video);
}

/// The file's SHA-256 already exists in the video room. Nothing was
/// copied (or the raced copy was removed again), nothing was
/// inserted, and [existingVideo] is the video already stored.
class VideoDuplicate extends VideoImportResult {
  final VideoItem existingVideo;
  final String sha256;
  const VideoDuplicate(this.existingVideo, this.sha256);
}

/// Row storage behind [VideoRepository]. The repository owns every
/// rule (format check, hashing, dedup, copying, deleting the file
/// with the row); a store only reads and writes rows. Production is
/// sqflite; tests use an in-memory store plus a temp folder, because
/// this repo deliberately has no sqflite test double.
abstract interface class VideoRowStore {
  /// Every video, newest first.
  Future<List<VideoItem>> getAll();

  /// Every row with this exact content hash, oldest first.
  Future<List<VideoItem>> findBySha256(String sha256);

  /// Inserts [video] unless its hash is already present. Returns the
  /// row that was already there, or null when [video] was inserted.
  /// The sqflite store re-checks inside a transaction, so two
  /// concurrent imports of the same bytes cannot both insert.
  Future<VideoItem?> insertIfAbsent(VideoItem video);

  Future<void> updateDurationMs(String id, int durationMs);

  Future<void> deleteById(String id);
}

class _SqfliteVideoRowStore implements VideoRowStore {
  final LocalDatabase _db;
  const _SqfliteVideoRowStore(this._db);

  @override
  Future<List<VideoItem>> getAll() async {
    final db = await _db.database;
    final rows = await db.query('videos', orderBy: 'added_at_ms DESC');
    return rows.map(VideoItem.fromMap).toList();
  }

  @override
  Future<List<VideoItem>> findBySha256(String sha256) async {
    final db = await _db.database;
    final rows = await db.query(
      'videos',
      where: 'sha256 = ?',
      whereArgs: [sha256],
      orderBy: 'added_at_ms ASC',
    );
    return rows.map(VideoItem.fromMap).toList();
  }

  @override
  Future<VideoItem?> insertIfAbsent(VideoItem video) async {
    final db = await _db.database;
    return db.transaction<VideoItem?>((txn) async {
      final raced = await txn.query(
        'videos',
        where: 'sha256 = ?',
        whereArgs: [video.sha256],
        limit: 1,
      );
      if (raced.isNotEmpty) return VideoItem.fromMap(raced.first);
      await txn.insert('videos', video.toMap());
      return null;
    });
  }

  @override
  Future<void> updateDurationMs(String id, int durationMs) async {
    final db = await _db.database;
    await db.update(
      'videos',
      {'duration_ms': durationMs},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> deleteById(String id) async {
    final db = await _db.database;
    await db.delete('videos', where: 'id = ?', whereArgs: [id]);
  }
}

/// The Btmus 3.1 video room: its own table, its own `btmu_video/`
/// folder, its own import path. Nothing here touches tracks, the
/// audio queue, X1, backup or Telegram — and backup does not include
/// videos in 3.1 (the Videos screen says so where the user can see
/// it). The import pattern is the audio library's, on purpose:
/// validate, SHA-256, dedup (purging stale rows whose file is gone),
/// copy to `<id>.<ext>`, insert with a transactional re-check.
class VideoRepository {
  final VideoRowStore _store;
  final Future<Directory> Function() _videoDirectory;
  final String Function() _newId;
  final int Function() _nowMs;

  static const _uuid = Uuid();

  VideoRepository(LocalDatabase db)
      : _store = _SqfliteVideoRowStore(db),
        _videoDirectory = (() => db.videoDirectory),
        _newId = _uuid.v4,
        _nowMs = (() => DateTime.now().millisecondsSinceEpoch);

  /// Test seam: same rules, caller-supplied rows, folder, ids, clock.
  VideoRepository.withStore({
    required VideoRowStore store,
    required Future<Directory> Function() videoDirectory,
    String Function()? newId,
    int Function()? nowMs,
  })  : _store = store,
        _videoDirectory = videoDirectory,
        _newId = newId ?? _uuid.v4,
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  Future<List<VideoItem>> getAllVideos() => _store.getAll();

  /// Imports [sourceFile] under its [originalFileName] (the picker's
  /// name for the file — the cached path a picker hands back is not
  /// trusted for the title or the extension).
  ///
  /// Throws [ValidationFailure] for a container this platform does
  /// not offer, a missing file, or an empty file. Acceptance is by
  /// extension only: the codec inside is judged by the native player
  /// when the video is opened, and the player says so honestly if it
  /// cannot decode it. The user's own file is never deleted or moved.
  ///
  /// [onCopyProgress], when given, receives 0.0–1.0 while the bytes
  /// are copied (whole percents only, so a large file does not flood
  /// the UI). Hashing comes first and has no progress to report.
  Future<VideoImportResult> importFile({
    required File sourceFile,
    required String originalFileName,
    VideoPlatform? platform,
    void Function(double progress)? onCopyProgress,
  }) async {
    final effectivePlatform = platform ?? currentVideoPlatform;
    final extension = videoExtensionOf(originalFileName);
    if (extension == null ||
        !videoExtensionsFor(effectivePlatform).contains(extension)) {
      throw ValidationFailure(
        '"$originalFileName" is not a video Btmus can offer on this '
        'phone. ${videoFormatNote(effectivePlatform)}',
        code: 'unsupported_video_format',
      );
    }
    if (!await sourceFile.exists()) {
      throw ValidationFailure(
        '"$originalFileName" could not be read any more.',
        code: 'video_source_missing',
      );
    }
    final sourceBytes = await sourceFile.length();
    if (sourceBytes <= 0) {
      throw ValidationFailure(
        '"$originalFileName" is empty.',
        code: 'video_source_empty',
      );
    }

    final hash = await Sha256Helper.hashFile(sourceFile);

    // Pre-insert dedup, mirroring the audio library: a hash whose
    // file is still on disk is a duplicate; a stale row whose file
    // is gone is purged so it neither blocks a good re-import nor
    // lingers as a broken entry.
    for (final candidate in await _store.findBySha256(hash)) {
      if (await File(candidate.localFilePath).exists()) {
        return VideoDuplicate(candidate, hash);
      }
      await _store.deleteById(candidate.id);
    }

    final videoId = _newId();
    final videoDir = await _videoDirectory();
    if (!await videoDir.exists()) await videoDir.create(recursive: true);
    final destFile = File(p.join(videoDir.path, '$videoId.$extension'));

    try {
      await _copyWithProgress(
          sourceFile, destFile, sourceBytes, onCopyProgress);
    } catch (_) {
      // A half-copied video must not linger in btmu_video/ with no
      // row pointing at it.
      if (await destFile.exists()) await destFile.delete();
      rethrow;
    }

    final video = VideoItem(
      id: videoId,
      title: videoTitleFromFileName(originalFileName),
      localFilePath: destFile.path,
      format: extension.toUpperCase(),
      fileSizeBytes: await destFile.length(),
      sha256: hash,
      // Unknown until the native player first opens the file.
      durationMs: null,
      addedAtMs: _nowMs(),
    );

    final raced = await _store.insertIfAbsent(video);
    if (raced != null) {
      if (await destFile.exists()) await destFile.delete();
      return VideoDuplicate(raced, hash);
    }
    return VideoImported(video);
  }

  /// Records the duration the native player reported, once it is
  /// known. A zero or negative duration is "not known", never stored;
  /// an unchanged value is not rewritten. Returns whether the row
  /// changed, so the caller only refreshes the list when it must.
  Future<bool> recordDuration(VideoItem video, Duration duration) async {
    final ms = duration.inMilliseconds;
    if (ms <= 0 || ms == video.durationMs) return false;
    await _store.updateDurationMs(video.id, ms);
    return true;
  }

  /// Deletes the row and the copied file together. Only ever called
  /// after the user confirms; the file the user originally picked is
  /// a different file and is never touched.
  Future<void> deleteVideo(VideoItem video) async {
    await _store.deleteById(video.id);
    final file = File(video.localFilePath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  static Future<void> _copyWithProgress(
    File source,
    File dest,
    int totalBytes,
    void Function(double progress)? onCopyProgress,
  ) async {
    final sink = dest.openWrite();
    var copied = 0;
    var lastPercent = -1;
    try {
      await for (final chunk in source.openRead()) {
        sink.add(chunk);
        copied += chunk.length;
        if (onCopyProgress != null && totalBytes > 0) {
          final percent = (copied * 100 ~/ totalBytes).clamp(0, 100);
          if (percent != lastPercent) {
            lastPercent = percent;
            onCopyProgress(percent / 100);
          }
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    onCopyProgress?.call(1.0);
  }
}
