import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/playlist_import/hls_downloader.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';

/// What probing one catalog entry learned before play/download.
class EntryProbe {
  final bool isLive;
  final bool isDrmProtected;

  /// The resolved nested playlist, when the entry was an HLS stream
  /// or a nested playlist. Null for direct files.
  final ParsedPlaylist? resolved;

  const EntryProbe({
    this.isLive = false,
    this.isDrmProtected = false,
    this.resolved,
  });
}

/// A downloaded entry waiting in temp for the caller to import into
/// the library (audio) or Videos (video) through the existing
/// dedup paths. The caller deletes [file] after import.
class DownloadedEntry {
  final File file;

  /// Lowercase extension without dot, e.g. `mp3`, `mp4`, `ts`.
  final String extension;
  final bool isVideo;

  /// True when this came from VOD HLS segment assembly: the bytes
  /// are concatenated TS (or fMP4 with an init segment), NOT a
  /// remuxed MP4. UI must say so plainly.
  final bool assembledHls;

  const DownloadedEntry({
    required this.file,
    required this.extension,
    required this.isVideo,
    this.assembledHls = false,
  });
}

class PlaylistServiceException implements Exception {
  final String message;
  const PlaylistServiceException(this.message);
  @override
  String toString() => message;
}

/// Phase 3 playlist engine glue: intake (link/file, content
/// detection), entry probing (live/DRM), and downloads. Every remote
/// byte goes through [SafeFetcher]; nothing here touches the DB —
/// imports go through LibraryRepository/VideoRepository in the UI.
class PlaylistService {
  final SafeFetcher _fetcher;
  final HlsDownloader _hls;
  final Future<Directory> Function() _tempDir;

  /// [urlValidator] is a test seam only (loopback fixtures);
  /// production always uses [SafeUrl.validate], LAN blocked.
  PlaylistService({
    SafeFetcher? fetcher,
    HlsDownloader? hlsDownloader,
    Future<Directory> Function()? tempDir,
    Uri Function(Uri)? urlValidator,
  })  : _fetcher = fetcher ?? SafeFetcher(),
        _hls = hlsDownloader ?? HlsDownloader(fetcher: fetcher),
        _tempDir = tempDir ?? getTemporaryDirectory,
        _validate = urlValidator ?? SafeUrl.validate;

  final Uri Function(Uri) _validate;

  static const int maxPlaylistBytes = 2 * 1024 * 1024;
  static const int maxDownloadBytes = 2 * 1024 * 1024 * 1024;

  /// Fetches and parses a playlist link. Detection is by content:
  /// a link with no `.m3u8` ending works, an HTML page does not.
  Future<ParsedPlaylist> loadFromUrl(Uri url) async {
    final safe = _validate(url);
    final result = await _fetcher.fetch(safe, maxBytes: maxPlaylistBytes);
    final content = utf8.decode(result.bytes, allowMalformed: true);
    if (!M3uParser.isPlaylistContent(content)) {
      throw const PlaylistServiceException(
        'That link is not an M3U/M3U8 playlist. Btmus checked the '
        'content, not the name — paste a playlist link.',
      );
    }
    return M3uParser.parse(content, baseUrl: result.finalUrl);
  }

  /// Reads a picked playlist file (browse option). Relative entry
  /// URLs in a local file have no base and stay unresolved-relative;
  /// absolute entry URLs work as usual.
  Future<ParsedPlaylist> loadFromFile(File file) async {
    final length = await file.length();
    if (length > maxPlaylistBytes) {
      throw const PlaylistServiceException(
        'That playlist file is over 2 MB — too large to browse safely.',
      );
    }
    final content = await file.readAsString();
    if (!M3uParser.isPlaylistContent(content)) {
      throw const PlaylistServiceException(
        'That file is not an M3U/M3U8 playlist. Btmus checked the '
        'content, not the name.',
      );
    }
    return M3uParser.parse(content);
  }

  /// Learns whether an entry is live / DRM before offering download.
  /// Direct files are never live. HLS/nested entries are fetched one
  /// level (master resolves to its best variant's media playlist).
  Future<EntryProbe> probeEntry(PlaylistEntry entry) async {
    switch (entry.kind) {
      case PlaylistEntryKind.audioFile:
      case PlaylistEntryKind.videoFile:
      case PlaylistEntryKind.unknown:
        return const EntryProbe();
      case PlaylistEntryKind.hlsStream:
      case PlaylistEntryKind.nestedPlaylist:
        final parsed = await loadFromUrl(entry.url);
        if (parsed.kind == PlaylistKind.hlsMaster &&
            parsed.bestVariant != null) {
          final media = await loadFromUrl(parsed.bestVariant!.url);
          return EntryProbe(
            isLive: media.isLive,
            isDrmProtected: media.isDrmProtected,
            resolved: media,
          );
        }
        return EntryProbe(
          isLive: parsed.isLive,
          isDrmProtected: parsed.isDrmProtected,
          resolved: parsed,
        );
    }
  }

  /// Downloads one non-live entry to a temp file.
  ///
  /// Live entries are refused here too (not only hidden in UI):
  /// Ahmed's rule is play-only for live. DRM is refused plainly.
  /// Nested catalog playlists are refused — browse them instead.
  Future<DownloadedEntry> downloadEntry(
    PlaylistEntry entry, {
    void Function(int received, int? total)? onProgress,
    SafeCancelToken? cancelToken,
  }) async {
    final dir = await _tempDir();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    switch (entry.kind) {
      case PlaylistEntryKind.audioFile:
      case PlaylistEntryKind.videoFile:
      case PlaylistEntryKind.unknown:
        final ext = _extensionOf(entry.url) ??
            (entry.isVideo ? 'mp4' : 'mp3');
        final out = File(p.join(dir.path, 'btmus-playlist-$stamp.$ext'));
        await _fetcher.downloadToFile(
          _validate(entry.url),
          out,
          maxBytes: maxDownloadBytes,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        return DownloadedEntry(
          file: out,
          extension: ext,
          isVideo: entry.isVideo,
        );
      case PlaylistEntryKind.hlsStream:
        final probe = await probeEntry(entry);
        if (probe.isLive) {
          throw const PlaylistServiceException(
            'This stream is live, so it can be played but not '
            'downloaded.',
          );
        }
        if (probe.isDrmProtected) {
          throw const PlaylistServiceException(
            'This stream is DRM-protected. Btmus will not download '
            'DRM streams.',
          );
        }
        final out = File(p.join(dir.path, 'btmus-playlist-$stamp.ts'));
        await _hls.downloadVod(
          playlistUrl: entry.url,
          outFile: out,
          onProgress: (done, total) => onProgress?.call(done, total),
          cancelToken: cancelToken,
        );
        return DownloadedEntry(
          file: out,
          extension: 'ts',
          isVideo: true,
          assembledHls: true,
        );
      case PlaylistEntryKind.nestedPlaylist:
        throw const PlaylistServiceException(
          'That entry is another playlist — open it and choose '
          'inside it.',
        );
    }
  }

  static String? _extensionOf(Uri url) {
    final name = url.pathSegments.isEmpty ? '' : url.pathSegments.last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return null;
    final ext = name.substring(dot + 1).toLowerCase();
    // Whitelist only: a crafted URL segment must never smuggle a
    // path separator into the temp filename (traversal).
    return RegExp(r'^[a-z0-9]{1,10}$').hasMatch(ext) ? ext : null;
  }
}
