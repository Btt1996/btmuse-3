import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/playlist_import/aes128.dart';
import 'package:btmu/features/playlist_import/hls_downloader.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal synthetic HLS origin on loopback.
class Origin {
  HttpServer? _server;
  final Map<String, FutureOr<void> Function(HttpRequest)> routes = {};
  final Map<String, int> hits = {};

  Uri get base => Uri.parse('http://127.0.0.1:${_server!.port}');
  Uri url(String path) => base.resolve(path);

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((req) async {
      final path = req.uri.path;
      hits[path] = (hits[path] ?? 0) + 1;
      final handler = routes[path];
      if (handler == null) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
        return;
      }
      await handler(req);
    });
  }

  Future<void> stop() async => _server?.close(force: true);

  void serve(String path, List<int> bytes,
      {String contentType = 'application/octet-stream'}) {
    routes[path] = (req) async {
      req.response.headers.contentType = ContentType.parse(contentType);
      req.response.add(bytes);
      await req.response.close();
    };
  }

  void serveText(String path, String text) => serve(path, utf8.encode(text),
      contentType: 'application/vnd.apple.mpegurl');
}

List<int> segBytes(int seed, int n) =>
    List<int>.generate(n, (i) => (seed * 31 + i * 7) & 0xff);

String mediaPlaylist(List<String> segmentPaths,
    {String extra = '', int mediaSequence = 0, bool endList = true}) {
  final b = StringBuffer()
    ..writeln('#EXTM3U')
    ..writeln('#EXT-X-VERSION:3')
    ..writeln('#EXT-X-TARGETDURATION:10')
    ..writeln('#EXT-X-MEDIA-SEQUENCE:$mediaSequence');
  if (extra.isNotEmpty) b.writeln(extra);
  for (final p in segmentPaths) {
    b
      ..writeln('#EXTINF:10.0,')
      ..writeln(p);
  }
  if (endList) b.writeln('#EXT-X-ENDLIST');
  return b.toString();
}

void main() {
  late Origin origin;
  late Directory tmp;
  late HlsDownloader downloader;

  setUp(() async {
    origin = Origin();
    await origin.start();
    tmp = await Directory.systemTemp.createTemp('hls_test_');
    downloader =
        HlsDownloader(fetcher: SafeFetcher(dnsValidator: (_) async {}));
  });

  tearDown(() async {
    await origin.stop();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  File out(String name) => File('${tmp.path}/$name');

  test('plain VOD: segments assembled byte-identical, in order', () async {
    final segs = [segBytes(1, 1000), segBytes(2, 17), segBytes(3, 4096)];
    for (var i = 0; i < segs.length; i++) {
      origin.serve('/seg$i.ts', segs[i]);
    }
    origin.serveText(
        '/vod.m3u8', mediaPlaylist(['/seg0.ts', '/seg1.ts', '/seg2.ts']));

    final progress = <(int, int)>[];
    final file = await downloader.downloadVod(
      playlistUrl: origin.url('/vod.m3u8'),
      outFile: out('plain.ts'),
      onProgress: (d, t) => progress.add((d, t)),
    );
    expect(await file.readAsBytes(), [...segs[0], ...segs[1], ...segs[2]]);
    expect(progress.first, (0, 3));
    expect(progress.last, (3, 3));
    // Temp resume dir cleaned on success.
    final leftovers =
        await tmp.list().where((e) => e.path.contains('.btmus-hls-')).toList();
    expect(leftovers, isEmpty);
  });

  test('master playlist resolves to best variant media playlist', () async {
    final seg = segBytes(9, 500);
    origin.serve('/hi0.ts', seg);
    origin.serveText('/hi.m3u8', mediaPlaylist(['/hi0.ts']));
    origin.serveText(
        '/master.m3u8',
        '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\n'
            '/lo.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080\n'
            '/hi.m3u8\n');
    final file = await downloader.downloadVod(
        playlistUrl: origin.url('/master.m3u8'), outFile: out('m.ts'));
    expect(await file.readAsBytes(), seg);
  });

  test('AES-128 with explicit IV decrypts segments', () async {
    final key = List<int>.generate(16, (i) => i * 3 + 1);
    final iv = List<int>.generate(16, (i) => 0xa0 + i);
    final plains = [segBytes(4, 100), segBytes(5, 33)];
    origin.serve('/key.bin', key);
    for (var i = 0; i < plains.length; i++) {
      origin.serve('/enc$i.ts', aes128CbcEncrypt(plains[i], key, iv));
    }
    final ivHex = iv.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    origin.serveText(
        '/enc.m3u8',
        mediaPlaylist(['/enc0.ts', '/enc1.ts'],
            extra: '#EXT-X-KEY:METHOD=AES-128,URI="/key.bin",IV=0x$ivHex'));
    final file = await downloader.downloadVod(
        playlistUrl: origin.url('/enc.m3u8'), outFile: out('enc.ts'));
    expect(await file.readAsBytes(), [...plains[0], ...plains[1]]);
  });

  test('AES-128 with media-sequence IV (no IV attribute)', () async {
    final key = List<int>.generate(16, (i) => 0x40 + i);
    List<int> seqIv(int seq) {
      final iv = List<int>.filled(16, 0);
      iv[15] = seq & 0xff;
      iv[14] = (seq >> 8) & 0xff;
      return iv;
    }

    final plains = [segBytes(6, 64), segBytes(7, 64)];
    origin.serve('/key.bin', key);
    for (var i = 0; i < plains.length; i++) {
      origin.serve('/s$i.ts', aes128CbcEncrypt(plains[i], key, seqIv(42 + i)));
    }
    origin.serveText(
        '/seq.m3u8',
        mediaPlaylist(['/s0.ts', '/s1.ts'],
            mediaSequence: 42,
            extra: '#EXT-X-KEY:METHOD=AES-128,URI="/key.bin"'));
    final file = await downloader.downloadVod(
        playlistUrl: origin.url('/seq.m3u8'), outFile: out('seq.ts'));
    expect(await file.readAsBytes(), [...plains[0], ...plains[1]]);
  });

  test('EXT-X-MAP init segment is written first', () async {
    final init = segBytes(20, 128);
    final seg = segBytes(21, 256);
    origin.serve('/init.mp4', init);
    origin.serve('/seg0.m4s', seg);
    origin.serveText('/fmp4.m3u8',
        mediaPlaylist(['/seg0.m4s'], extra: '#EXT-X-MAP:URI="/init.mp4"'));
    final file = await downloader.downloadVod(
        playlistUrl: origin.url('/fmp4.m3u8'), outFile: out('f.mp4'));
    expect(await file.readAsBytes(), [...init, ...seg]);
  });

  test('live playlist (no ENDLIST) is refused plainly', () async {
    origin.serve('/seg0.ts', segBytes(1, 10));
    origin.serveText('/live.m3u8', mediaPlaylist(['/seg0.ts'], endList: false));
    await expectLater(
      downloader.downloadVod(
          playlistUrl: origin.url('/live.m3u8'), outFile: out('live.ts')),
      throwsA(isA<HlsDownloadException>()
          .having((e) => e.message, 'message', contains('live'))),
    );
    expect(await out('live.ts').exists(), isFalse);
  });

  test('DRM key method is refused plainly', () async {
    origin.serve('/seg0.ts', segBytes(1, 10));
    origin.serveText(
        '/drm.m3u8',
        mediaPlaylist(['/seg0.ts'],
            extra: '#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://example/key"'));
    await expectLater(
      downloader.downloadVod(
          playlistUrl: origin.url('/drm.m3u8'), outFile: out('drm.ts')),
      throwsA(isA<HlsDownloadException>()
          .having((e) => e.message, 'message', contains('DRM'))),
    );
    expect(await out('drm.ts').exists(), isFalse);
  });

  test('cancel cleans temp dir and leaves no partial output', () async {
    final gate = Completer<void>();
    final requested = Completer<void>();
    origin.serveText('/slow.m3u8', mediaPlaylist(['/slow0.ts']));
    origin.routes['/slow0.ts'] = (req) async {
      if (!requested.isCompleted) requested.complete();
      await gate.future;
      try {
        req.response.add(segBytes(1, 100));
        await req.response.close();
      } catch (_) {
        // Client went away after cancel; fine.
      }
    };
    final token = SafeCancelToken();
    final future = downloader.downloadVod(
      playlistUrl: origin.url('/slow.m3u8'),
      outFile: out('slow.ts'),
      cancelToken: token,
    );
    await requested.future.timeout(const Duration(seconds: 10));
    token.cancel();
    if (!gate.isCompleted) gate.complete();
    await expectLater(future, throwsA(isA<HlsDownloadException>()));
    expect(await out('slow.ts').exists(), isFalse);
    final leftovers =
        await tmp.list().where((e) => e.path.contains('.btmus-hls-')).toList();
    expect(leftovers, isEmpty);
  });

  test('resume reuses complete segment files from a failed run', () async {
    final segs = [segBytes(11, 300), segBytes(12, 300)];
    origin.serve('/r0.ts', segs[0]);
    // Second segment fails on the first run.
    origin.routes['/r1.ts'] = (req) async {
      req.response.statusCode = HttpStatus.internalServerError;
      await req.response.close();
    };
    origin.serveText('/r.m3u8', mediaPlaylist(['/r0.ts', '/r1.ts']));

    await expectLater(
      downloader.downloadVod(
          playlistUrl: origin.url('/r.m3u8'), outFile: out('r.ts')),
      throwsA(isA<HlsDownloadException>()),
    );
    final r0HitsAfterFail = origin.hits['/r0.ts'] ?? 0;
    expect(r0HitsAfterFail, 1);

    // Origin recovers; retry must reuse segment 0, not re-fetch it.
    origin.serve('/r1.ts', segs[1]);
    final file = await downloader.downloadVod(
        playlistUrl: origin.url('/r.m3u8'), outFile: out('r.ts'));
    expect(await file.readAsBytes(), [...segs[0], ...segs[1]]);
    expect(origin.hits['/r0.ts'], r0HitsAfterFail,
        reason: 'complete segment file should be reused on resume');
  });

  test('segment-count and total-size caps are enforced', () async {
    origin.serve('/c0.ts', segBytes(1, 1000));
    origin.serve('/c1.ts', segBytes(2, 1000));
    origin.serveText('/c.m3u8', mediaPlaylist(['/c0.ts', '/c1.ts']));
    await expectLater(
      downloader.downloadVod(
          playlistUrl: origin.url('/c.m3u8'),
          outFile: out('c.ts'),
          maxSegments: 1),
      throwsA(isA<HlsDownloadException>()),
    );
    await expectLater(
      downloader.downloadVod(
          playlistUrl: origin.url('/c.m3u8'),
          outFile: out('c.ts'),
          maxTotalBytes: 500),
      throwsA(isA<HlsDownloadException>()),
    );
  });
}
