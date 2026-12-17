/// HLS VOD downloader: fetches a media playlist and its segments through
/// [SafeFetcher] and concatenates them into one file.
///
/// Honest format note: the output is the concatenated segments exactly as
/// served — MPEG-TS for `.ts` segments, or fragmented MP4 when the
/// playlist carries an `EXT-X-MAP` init segment. There is NO remuxing or
/// transmuxing here, and nothing renames TS bytes to `.mp4` to fake it.
/// A concatenated `.ts` may not play in iOS AVPlayer (which expects
/// MP4/MOV containers); the caller/UI must state the real format and
/// that limitation to the user.
///
/// Supported: VOD media playlists (`EXT-X-ENDLIST` present), master
/// playlists (best variant, depth-capped, loop-detected), unencrypted
/// segments, whole-segment `AES-128` (explicit IV or media-sequence IV),
/// and `EXT-X-MAP` init segments (fetched first, assumed unencrypted,
/// as is standard for fMP4).
///
/// Refused plainly, never promised: live playlists (no `EXT-X-ENDLIST`)
/// and DRM key methods (`SAMPLE-AES`, Widevine/FairPlay/PlayReady, …).
/// Only `NONE` and `AES-128` key methods are accepted.
///
/// Resume: segment files live in `<outFile.parent>/.btmus-hls-<hash>/`
/// while downloading. If a previous run failed (not cancelled), complete
/// segment files (size > 0) found there on a later run for the same
/// playlist URL are reused instead of re-fetched. This trusts that the
/// same playlist URL still serves the same segments. Cancellation
/// deletes the temp directory and leaves no partial output file.
library;

import 'dart:convert';
import 'dart:io';

import '../../core/networking/safe_url.dart';
import 'aes128.dart';
import 'm3u_parser.dart';

class HlsDownloadException implements Exception {
  HlsDownloadException(this.message);
  final String message;
  @override
  String toString() => 'HlsDownloadException: $message';
}

class HlsDownloader {
  HlsDownloader({SafeFetcher? fetcher}) : _fetcher = fetcher ?? SafeFetcher();

  final SafeFetcher _fetcher;

  static const int _playlistCapBytes = 2 * 1024 * 1024;
  static const int _segmentCapBytes = 64 * 1024 * 1024;
  static const int _concurrency = 4;
  static const int _maxMasterDepth = 3;

  /// Downloads the VOD stream at [playlistUrl] into [outFile].
  ///
  /// [onProgress] reports (segmentsDone, segmentsTotal).
  /// Throws [HlsDownloadException] for live/DRM/oversized/invalid
  /// playlists and on cancellation.
  Future<File> downloadVod({
    required Uri playlistUrl,
    required File outFile,
    void Function(int done, int total)? onProgress,
    SafeCancelToken? cancelToken,
    int maxSegments = 2000,
    int maxTotalBytes = 2 * 1024 * 1024 * 1024,
  }) async {
    final tempDir =
        Directory('${outFile.parent.path}/.btmus-hls-${_hashUrl(playlistUrl)}');
    try {
      _throwIfCancelled(cancelToken);
      final playlist = await _resolveMediaPlaylist(playlistUrl, cancelToken);

      if (playlist.isLive || !playlist.hasEndList) {
        throw HlsDownloadException(
            'This is a live stream (no EXT-X-ENDLIST). Live HLS download '
            'is not supported.');
      }
      final method = (playlist.keyMethod ?? 'NONE').toUpperCase();
      if (method != 'NONE' && method != 'AES-128') {
        throw HlsDownloadException(
            'This stream is DRM-protected (EXT-X-KEY METHOD=$method). '
            'DRM content cannot be downloaded.');
      }
      final segments = playlist.segments;
      if (segments.isEmpty) {
        throw HlsDownloadException('Playlist contains no segments.');
      }
      if (segments.length > maxSegments) {
        throw HlsDownloadException(
            'Playlist has ${segments.length} segments, over the limit '
            'of $maxSegments.');
      }

      List<int>? key;
      if (method == 'AES-128') {
        final keyUri = playlist.keyUri;
        if (keyUri == null) {
          throw HlsDownloadException(
              'AES-128 playlist is missing its EXT-X-KEY URI.');
        }
        final keyResult = await _fetcher.fetch(keyUri, maxBytes: 1024);
        if (keyResult.bytes.length != 16) {
          throw HlsDownloadException('AES-128 key must be 16 bytes, got '
              '${keyResult.bytes.length}.');
        }
        key = keyResult.bytes;
      }

      await outFile.parent.create(recursive: true);
      await tempDir.create(recursive: true);

      var totalBytes = 0;
      void account(int n) {
        totalBytes += n;
        if (totalBytes > maxTotalBytes) {
          throw HlsDownloadException(
              'Download exceeds the size limit of $maxTotalBytes bytes.');
        }
      }

      // EXT-X-MAP init segment first (plain; see library doc).
      File? initPart;
      final mapUri = playlist.mapUri;
      if (mapUri != null) {
        initPart = File('${tempDir.path}/init.part');
        if (!await _isComplete(initPart)) {
          _throwIfCancelled(cancelToken);
          final tmp = File('${initPart.path}.tmp');
          await _fetcher.downloadToFile(mapUri, tmp,
              maxBytes: _segmentCapBytes, cancelToken: cancelToken);
          await tmp.rename(initPart.path);
        }
        account(await initPart.length());
      }

      final parts = List<File>.generate(
          segments.length,
          (i) =>
              File('${tempDir.path}/seg-${i.toString().padLeft(6, '0')}.part'));

      var done = 0;
      onProgress?.call(0, segments.length);
      var nextIndex = 0;
      Object? firstError;

      Future<void> worker() async {
        while (firstError == null) {
          _throwIfCancelled(cancelToken);
          final i = nextIndex++;
          if (i >= segments.length) return;
          try {
            final part = parts[i];
            if (!await _isComplete(part)) {
              await _fetchSegment(
                url: segments[i].url,
                part: part,
                key: key,
                iv: key == null ? null : _ivFor(playlist, i),
                cancelToken: cancelToken,
              );
            }
            account(await part.length());
            done++;
            onProgress?.call(done, segments.length);
          } catch (e) {
            firstError ??= e;
            return;
          }
        }
      }

      await Future.wait(List.generate(_concurrency, (_) => worker()));
      if (firstError != null) throw firstError!;

      // Assemble streaming, in order, into a temp file; rename into
      // place so a cancelled/failed assembly never leaves a partial
      // output file behind.
      _throwIfCancelled(cancelToken);
      final assembled = File('${tempDir.path}/assembled.tmp');
      final sink = assembled.openWrite();
      try {
        if (initPart != null) await sink.addStream(initPart.openRead());
        for (final part in parts) {
          _throwIfCancelled(cancelToken);
          await sink.addStream(part.openRead());
        }
      } finally {
        await sink.close();
      }
      _throwIfCancelled(cancelToken);
      if (await outFile.exists()) await outFile.delete();
      await assembled.rename(outFile.path);

      // Success: temp segment files are no longer needed.
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      return outFile;
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        // Cancellation cleans up temp files and any partial output.
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
        throw HlsDownloadException('Download cancelled.');
      }
      if (e is HlsDownloadException) rethrow;
      // Other failures keep the temp directory so a retry can resume
      // from complete segment files.
      throw HlsDownloadException('HLS download failed: $e');
    }
  }

  Future<ParsedPlaylist> _resolveMediaPlaylist(
      Uri url, SafeCancelToken? cancelToken) async {
    final visited = <String>{};
    var current = url;
    for (var depth = 0;; depth++) {
      _throwIfCancelled(cancelToken);
      if (!visited.add(current.toString())) {
        throw HlsDownloadException('Playlist redirects in a loop at $current.');
      }
      final result = await _fetcher.fetch(current, maxBytes: _playlistCapBytes);
      final content = utf8.decode(result.bytes, allowMalformed: true);
      final playlist = M3uParser.parse(content, baseUrl: result.finalUrl);
      switch (playlist.kind) {
        case PlaylistKind.hlsMedia:
          return playlist;
        case PlaylistKind.hlsMaster:
          if (depth >= _maxMasterDepth) {
            throw HlsDownloadException(
                'Master playlist nesting exceeds $_maxMasterDepth levels.');
          }
          final best = playlist.bestVariant;
          if (best == null) {
            throw HlsDownloadException(
                'Master playlist has no playable variant.');
          }
          current = best.url;
        case PlaylistKind.catalog:
        case PlaylistKind.unknown:
          throw HlsDownloadException('That URL is not an HLS stream playlist.');
      }
    }
  }

  Future<void> _fetchSegment({
    required Uri url,
    required File part,
    required List<int>? key,
    required List<int>? iv,
    required SafeCancelToken? cancelToken,
  }) async {
    _throwIfCancelled(cancelToken);
    final tmp = File('${part.path}.tmp');
    if (await tmp.exists()) await tmp.delete();
    await _fetcher.downloadToFile(url, tmp,
        maxBytes: _segmentCapBytes, cancelToken: cancelToken);
    if (key == null) {
      await tmp.rename(part.path);
      return;
    }
    // Encrypted segment: bounded by the 64 MB per-segment cap, so
    // reading it whole for decryption keeps memory bounded.
    final cipher = await tmp.readAsBytes();
    final List<int> plain;
    try {
      plain = aes128CbcDecrypt(cipher, key, iv!);
    } on FormatException catch (e) {
      throw HlsDownloadException(
          'Could not decrypt segment $url (${e.message}).');
    }
    final plainTmp = File('${part.path}.plain.tmp');
    await plainTmp.writeAsBytes(plain, flush: true);
    await plainTmp.rename(part.path);
    if (await tmp.exists()) await tmp.delete();
  }

  /// IV from EXT-X-KEY IV attribute if present, else the media sequence
  /// number (mediaSequence + segment index) as a 128-bit big-endian
  /// integer, per RFC 8216 §5.2.
  List<int> _ivFor(ParsedPlaylist playlist, int index) {
    final hexIv = playlist.keyIvHex;
    if (hexIv != null && hexIv.isNotEmpty) {
      var h = hexIv.trim().toLowerCase();
      if (h.startsWith('0x')) h = h.substring(2);
      if (h.length > 32 || h.isEmpty || !RegExp(r'^[0-9a-f]+$').hasMatch(h)) {
        throw HlsDownloadException('Invalid EXT-X-KEY IV: $hexIv');
      }
      h = h.padLeft(32, '0');
      return [
        for (var i = 0; i < 32; i += 2)
          int.parse(h.substring(i, i + 2), radix: 16)
      ];
    }
    var seq = playlist.mediaSequence + index;
    final iv = List<int>.filled(16, 0);
    for (var i = 15; i >= 0 && seq > 0; i--) {
      iv[i] = seq & 0xff;
      seq >>= 8;
    }
    return iv;
  }

  Future<bool> _isComplete(File f) async =>
      await f.exists() && await f.length() > 0;

  void _throwIfCancelled(SafeCancelToken? token) {
    if (token?.isCancelled ?? false) {
      throw HlsDownloadException('Download cancelled.');
    }
  }

  /// Stable short hash of the playlist URL for the resume directory.
  /// Two FNV-1a 32-bit passes with different seeds; not cryptographic.
  String _hashUrl(Uri url) {
    final s = url.toString();
    int fnv(int seed) {
      var h = seed;
      for (final c in s.codeUnits) {
        h ^= c & 0xff;
        h = (h * 0x01000193) & 0xffffffff;
        h ^= (c >> 8) & 0xff;
        h = (h * 0x01000193) & 0xffffffff;
      }
      return h;
    }

    final a = fnv(0x811c9dc5).toRadixString(16).padLeft(8, '0');
    final b = fnv(0x01000193).toRadixString(16).padLeft(8, '0');
    return '$a$b';
  }
}
