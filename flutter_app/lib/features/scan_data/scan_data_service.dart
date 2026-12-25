import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/utilities/sha256_helper.dart';
import '../../core/utilities/tag_writer/tag_writer.dart';
import '../../data/models/track.dart';
import '../../data/repositories/library_repository.dart';
import 'cover_sources.dart';
import 'custom_cover_source.dart';

enum ScanOutcome {
  embedded,
  sidecarOnly,

  /// Title/artist/album/genre (+cover) written into the file and DB.
  metadataSaved,

  /// Format cannot hold tags in-file (e.g. WAV): saved DB-only, which
  /// still lands in the .btmu backup (songs + track metadata).
  metadataDbOnly,
  notFound,
  needsChoice,
  sourceError
}

class ScanResult {
  const ScanResult(this.outcome,
      {this.candidates = const [], this.candidate, this.track, this.message});
  final ScanOutcome outcome;
  final List<CoverCandidate> candidates;

  /// The candidate behind a confident/cover-only result, so the sheet
  /// can offer "save scanned title/artist/album too" afterwards.
  final CoverCandidate? candidate;

  /// Updated track after a metadata save.
  final Track? track;
  final String? message;
}

/// Scan data of song: keyless cover lookup, confident match only,
/// picture stuck inside the song file itself. No separate image is
/// ever shown in Photos/Downloads; the artwork cache copy exists only
/// so Btmus islands render instantly.
///
/// Metadata (scanned or manual) is only saved on the user's explicit
/// tap — a confident scan embeds the cover alone and never silently
/// overwrites title/artist/album/genre.
class ScanDataService {
  ScanDataService({
    required this.library,
    CoverSearchService? search,
    Future<Directory> Function()? artworkDir,
  })  : _search = search ?? CoverSearchService(),
        _artworkDir = artworkDir ?? _defaultArtworkDir;

  /// 4.2 (item 7): builds the service with the user's custom cover
  /// sources (Settings → Cover check custom source) included. Async
  /// because the custom list lives in SharedPreferences.
  static Future<ScanDataService> withCustomSources({
    required LibraryRepository library,
  }) async {
    final configs = await CustomCoverSourceStore.load();
    final custom = [
      for (final c in configs)
        if (c.validate() == null) CustomCoverSource(c),
    ];
    return ScanDataService(
      library: library,
      search: CoverSearchService(customSources: custom),
    );
  }

  final LibraryRepository library;
  final CoverSearchService _search;
  final Future<Directory> Function() _artworkDir;

  /// Crash audit 2026-12-25 (item 6): cover/metadata saves are
  /// serialized process-wide. Two overlapping saves (double-tap,
  /// scan-all + manual save) each held whole song files in RAM and
  /// raced writes to the same file — a jetsam/crash recipe. One at
  /// a time, queued in tap order.
  static Future<void> _saveChain = Future<void>.value();

  static Future<T> _serialized<T>(Future<T> Function() work) {
    final result = _saveChain.then((_) => work());
    // Keep the chain alive past failures without swallowing the
    // caller's own error.
    _saveChain = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// TagWriter rebuilds the whole song file in memory (~3x file
  /// size across original/updated/readback) synchronously. Run it in
  /// a background isolate so the UI isolate never stalls (watchdog)
  /// and the copies die with the isolate. Only sendable values
  /// cross (paths/strings/bytes).
  static Future<TagEmbedResult> _embedCoverOffThread({
    required String path,
    required String format,
    required Uint8List image,
    required String mimeType,
  }) =>
      Isolate.run(() => TagWriter.embedCover(
            file: File(path),
            format: format,
            image: image,
            mimeType: mimeType,
          ));

  static Future<TagSaveResult> _writeMetadataOffThread({
    required String path,
    required String format,
    required String title,
    required String artist,
    required String album,
    required String genre,
    Uint8List? cover,
    String? coverMimeType,
  }) =>
      Isolate.run(() => TagWriter.writeMetadata(
            file: File(path),
            format: format,
            title: title,
            artist: artist,
            album: album,
            genre: genre,
            cover: cover,
            coverMimeType: coverMimeType,
          ));

  static Future<Directory> _defaultArtworkDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'artwork'));
    await dir.create(recursive: true);
    return dir;
  }

  CoverQuery queryFor(Track track) => CoverQuery(
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationSeconds: track.durationSeconds,
      );

  Future<ScanResult> scan(Track track) async {
    final result = await _search.searchDetailed(queryFor(track));
    final candidates = result.candidates;
    final plausible = candidates.where((c) => c.score >= 35).take(6).toList();
    if (plausible.isEmpty) {
      if (result.failedSources.length >= 2) {
        return ScanResult(ScanOutcome.sourceError,
            message:
                'Cover sources unreachable (${result.failedSources.join(', ')}). '
                'Check connection and try again. Nothing was changed.');
      }
      return ScanResult(ScanOutcome.notFound,
          message: result.failedSources.isEmpty
              ? 'No cover found for this song. Nothing was changed.'
              : 'No cover found (${result.failedSources.join(', ')} unreachable). '
                  'Try again later. Nothing was changed.');
    }
    final top = plausible.first;
    final margin = plausible.length < 2 ? 100 : top.score - plausible[1].score;
    if (top.score >= 85 && margin >= 5) {
      return applyCandidate(track, top);
    }
    return ScanResult(ScanOutcome.needsChoice,
        candidates: plausible, message: 'Choose the right cover.');
  }

  Future<File> _songFile(Track track) async {
    final file = File(track.localFilePath);
    if (!await file.exists()) {
      throw const TagWriterException('Song file is missing on this phone.');
    }
    return file;
  }

  /// Item 5 root cause: the cache file used to be overwritten at the
  /// SAME path (`<trackId>.jpg`) on every cover save. Flutter's
  /// image cache keys FileImage by path, and CoverColourCache keys
  /// by trackId+path, so player/mini/library/sea all kept showing
  /// the OLD cover. Now every save writes a NEW versioned path
  /// (atomic temp+rename), the DB row points at it, and every cache
  /// key changes — the selected cover appears everywhere. The
  /// previous cached file is deleted best-effort after the DB
  /// update (see [_deleteStaleArtwork]).
  Future<String> _cacheArtwork(
      Track track, List<int> bytes, String mimeType) async {
    final dir = await _artworkDir();
    final ext = mimeType.contains('png') ? 'png' : 'jpg';
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final cache = File(p.join(dir.path, '${track.id}_$stamp.$ext'));
    final temp = File('${cache.path}.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(cache.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
    return cache.path;
  }

  /// Best-effort removal of the previous cached cover after a save
  /// replaced it. Only files inside the artwork cache dir are
  /// touched; a failure just leaves an orphan, never fails the save.
  Future<void> _deleteStaleArtwork(String? oldPath, String newPath) async {
    if (oldPath == null || oldPath.isEmpty || oldPath == newPath) return;
    try {
      final dir = await _artworkDir();
      if (!p.isWithin(dir.path, oldPath)) return;
      final old = File(oldPath);
      if (await old.exists()) await old.delete();
    } catch (_) {}
  }

  /// Cover only — title/artist/album/genre are NOT overwritten.
  /// The candidate rides along in the result so the user can still
  /// choose to save the scanned data afterwards.
  Future<ScanResult> applyCandidate(Track track, CoverCandidate c) =>
      _serialized(() => _applyCandidate(track, c));

  Future<ScanResult> _applyCandidate(Track track, CoverCandidate c) async {
    final file = await _songFile(track);
    final img = await _search.downloadCover(c);
    // Cache first (atomic, versioned): if embedding then fails, the
    // orphan cache file is removed and nothing has changed.
    final artworkPath = await _cacheArtwork(track, img.bytes, img.mimeType);
    final TagEmbedResult result;
    try {
      result = await _embedCoverOffThread(
        path: file.path,
        format: track.format,
        image: img.bytes,
        mimeType: img.mimeType,
      );
    } catch (_) {
      await _deleteStaleArtwork(artworkPath, '');
      rethrow;
    }
    final hash = await Sha256Helper.hashFile(file);
    final size = await file.length();
    await library.updateTrackAfterArtworkEmbed(
      trackId: track.id,
      sha256: hash,
      fileSizeBytes: size,
      artworkPath: artworkPath,
    );
    await _deleteStaleArtwork(track.artworkPath, artworkPath);
    return ScanResult(
      result == TagEmbedResult.embedded
          ? ScanOutcome.embedded
          : ScanOutcome.sidecarOnly,
      candidate: c,
      track: track.copyWith(
          sha256: hash, fileSizeBytes: size, artworkPath: artworkPath),
      message: result == TagEmbedResult.embedded
          ? 'Cover is now inside the song file.'
          : 'This format cannot hold a picture inside the file, so Btmus keeps it with the song.',
    );
  }

  /// Saves title/artist/album/genre into BOTH the song file tags
  /// (MP3 ID3, M4A atoms, FLAC Vorbis, Ogg/Opus comments; atomic
  /// temp-write + re-parse verify in [TagWriter.writeMetadata]) and
  /// the DB row — so the .btmu backup (songs + track metadata)
  /// contains the saved data either way.
  ///
  /// With [candidate], its cover is downloaded first and embedded in
  /// the same write (set [downloadCandidateCover] false when that
  /// cover was already embedded by [applyCandidate]). Unsupported
  /// formats (WAV/AAC/unknown) save DB-only and say so in the result;
  /// the file is left unchanged. Empty [genre] clears it; null keeps
  /// the track's current genre. Title must not be empty.
  Future<ScanResult> saveMetadata(
    Track track, {
    required String title,
    required String artist,
    required String album,
    String? genre,
    CoverCandidate? candidate,
    bool downloadCandidateCover = true,
  }) =>
      _serialized(() => _saveMetadata(
            track,
            title: title,
            artist: artist,
            album: album,
            genre: genre,
            candidate: candidate,
            downloadCandidateCover: downloadCandidateCover,
          ));

  Future<ScanResult> _saveMetadata(
    Track track, {
    required String title,
    required String artist,
    required String album,
    String? genre,
    CoverCandidate? candidate,
    bool downloadCandidateCover = true,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw const TagWriterException('Title cannot be empty.');
    }
    final cleanArtist = artist.trim();
    final cleanAlbum = album.trim();
    final cleanGenre = genre == null
        ? track.genre
        : (genre.trim().isEmpty ? null : genre.trim());

    final file = await _songFile(track);
    // Download before touching anything: a failed cover download
    // changes neither file nor DB.
    ({Uint8List bytes, String mimeType})? cover;
    if (candidate != null && downloadCandidateCover) {
      final img = await _search.downloadCover(candidate);
      cover = (bytes: img.bytes, mimeType: img.mimeType);
    }

    // Cache the cover first (versioned, atomic); removed again if
    // the tag write fails, so a failed save changes nothing.
    String? artworkPath;
    if (cover != null) {
      artworkPath = await _cacheArtwork(track, cover.bytes, cover.mimeType);
    }
    final TagSaveResult saved;
    try {
      saved = await _writeMetadataOffThread(
        path: file.path,
        format: track.format,
        title: cleanTitle,
        artist: cleanArtist,
        album: cleanAlbum,
        genre: cleanGenre ?? '',
        cover: cover?.bytes,
        coverMimeType: cover?.mimeType,
      );
    } catch (_) {
      if (artworkPath != null) {
        await _deleteStaleArtwork(artworkPath, '');
      }
      rethrow;
    }
    final hash = await Sha256Helper.hashFile(file);
    final size = await file.length();
    await library.updateTrackAfterMetadataSave(
      trackId: track.id,
      title: cleanTitle,
      artist: cleanArtist,
      album: cleanAlbum,
      genre: cleanGenre,
      sha256: hash,
      fileSizeBytes: size,
      artworkPath: artworkPath,
    );
    if (artworkPath != null) {
      await _deleteStaleArtwork(track.artworkPath, artworkPath);
    }
    final updated = Track(
      id: track.id,
      title: cleanTitle,
      artist: cleanArtist,
      album: cleanAlbum,
      genre: cleanGenre,
      durationSeconds: track.durationSeconds,
      localFilePath: track.localFilePath,
      artworkPath: artworkPath ?? track.artworkPath,
      artworkUrl: track.artworkUrl,
      format: track.format,
      fileSizeBytes: size,
      sha256: hash,
      sourceProvider: track.sourceProvider,
      telegramFileUniqueId: track.telegramFileUniqueId,
      isFavorite: track.isFavorite,
      playCount: track.playCount,
      lastPlayedAtMs: track.lastPlayedAtMs,
      addedAtMs: track.addedAtMs,
      bpm: track.bpm,
      energyScore: track.energyScore,
      isAnalysisEstimated: track.isAnalysisEstimated,
    );
    return ScanResult(
      saved.embeddedInFile
          ? ScanOutcome.metadataSaved
          : ScanOutcome.metadataDbOnly,
      candidate: candidate,
      track: updated,
      message: saved.embeddedInFile
          ? 'Saved into the song file and your Btmus library.'
          : 'This format cannot hold data inside the file, so Btmus saved it '
              'with the song — it is included in your .btmu backup.',
    );
  }

  /// Scan every song with no artwork. Throttled by source queue,
  /// progress + cancel, uncertain songs skipped (never wrong cover).
  Future<({int done, int skipped, int failed})> scanAllMissing({
    required List<Track> tracks,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final missing = tracks
        .where((t) => t.artworkPath == null || t.artworkPath!.isEmpty)
        .toList();
    var done = 0, skipped = 0, failed = 0;
    for (var i = 0; i < missing.length; i++) {
      if (isCancelled?.call() ?? false) break;
      try {
        final r = await scan(missing[i]);
        if (r.outcome == ScanOutcome.embedded ||
            r.outcome == ScanOutcome.sidecarOnly) {
          done++;
        } else {
          skipped++;
        }
      } catch (_) {
        failed++;
      }
      onProgress?.call(i + 1, missing.length);
    }
    return (done: done, skipped: skipped, failed: failed);
  }
}
