import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/utilities/sha256_helper.dart';
import '../../core/utilities/tag_writer/tag_writer.dart';
import '../../data/models/track.dart';
import '../../data/repositories/library_repository.dart';
import 'cover_sources.dart';

enum ScanOutcome { embedded, sidecarOnly, notFound, needsChoice }

class ScanResult {
  const ScanResult(this.outcome, {this.candidates = const [], this.message});
  final ScanOutcome outcome;
  final List<CoverCandidate> candidates;
  final String? message;
}

/// Scan data of song: keyless cover lookup, confident match only,
/// picture stuck inside the song file itself. No separate image is
/// ever shown in Photos/Downloads; the artwork cache copy exists only
/// so Btmus islands render instantly.
class ScanDataService {
  ScanDataService({
    required this.library,
    CoverSearchService? search,
    Future<Directory> Function()? artworkDir,
  })  : _search = search ?? CoverSearchService(),
        _artworkDir = artworkDir ?? _defaultArtworkDir;

  final LibraryRepository library;
  final CoverSearchService _search;
  final Future<Directory> Function() _artworkDir;

  static Future<Directory> _defaultArtworkDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'artwork'));
    await dir.create(recursive: true);
    return dir;
  }

  CoverQuery queryFor(Track track) => CoverQuery(
        title: CoverSearchService.cleanForSearch(track.title),
        artist: CoverSearchService.cleanForSearch(track.artist),
        album: CoverSearchService.cleanForSearch(track.album),
        durationSeconds: track.durationSeconds,
      );

  Future<ScanResult> scan(Track track) async {
    final candidates = await _search.search(queryFor(track));
    if (candidates.isEmpty || candidates.first.score < 55) {
      return const ScanResult(ScanOutcome.notFound,
          message: 'No confident cover found. Nothing was changed.');
    }
    if (candidates.first.score < 80) {
      return ScanResult(ScanOutcome.needsChoice,
          candidates: candidates.where((c) => c.score >= 55).take(6).toList(),
          message: 'Choose the right cover.');
    }
    return applyCandidate(track, candidates.first);
  }

  Future<ScanResult> applyCandidate(Track track, CoverCandidate c) async {
    final file = File(track.localFilePath);
    if (!await file.exists()) {
      throw const TagWriterException('Song file is missing on this phone.');
    }
    final img = await _search.downloadCover(c);
    final result = await TagWriter.embedCover(
      file: file,
      format: track.format,
      image: img.bytes,
      mimeType: img.mimeType,
    );
    // Artwork cache for instant island rendering.
    final dir = await _artworkDir();
    final ext = img.mimeType.contains('png') ? 'png' : 'jpg';
    final cache = File(p.join(dir.path, '${track.id}.$ext'));
    await cache.writeAsBytes(img.bytes, flush: true);
    final hash = await Sha256Helper.hashFile(file);
    final size = await file.length();
    await library.updateTrackAfterArtworkEmbed(
      trackId: track.id,
      sha256: hash,
      fileSizeBytes: size,
      artworkPath: cache.path,
    );
    return ScanResult(
      result == TagEmbedResult.embedded
          ? ScanOutcome.embedded
          : ScanOutcome.sidecarOnly,
      message: result == TagEmbedResult.embedded
          ? 'Cover is now inside the song file.'
          : 'This format cannot hold a picture inside the file, so Btmus keeps it with the song.',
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
