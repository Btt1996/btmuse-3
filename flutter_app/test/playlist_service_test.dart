import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';
import 'package:btmu/features/playlist_import/playlist_service.dart';

void main() {
  late HttpServer server;
  late Uri base;
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('btmus-playlist-test');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      switch (req.uri.path) {
        case '/list': // no extension: content detection must work
          req.response.write('#EXTM3U\n'
              '#EXTINF:-1 group-title="Sea" tvg-logo="/logo.png",Song One\n'
              '/song.mp3\n'
              '#EXTINF:-1 group-title="Live",Channel\n'
              '/live.m3u8\n');
        case '/song.mp3':
          req.response.add([1, 2, 3, 4, 5]);
        case '/live.m3u8':
          req.response.write('#EXTM3U\n'
              '#EXT-X-TARGETDURATION:6\n'
              '#EXTINF:6,\nseg1.ts\n');
        case '/page.html':
          req.response.write('<html>not a playlist</html>');
        default:
          req.response.statusCode = 404;
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  PlaylistService service() => PlaylistService(
        fetcher: SafeFetcher(dnsValidator: (_) async {}),
        tempDir: () async => temp,
        urlValidator: (u) => u,
      );

  test('link without extension detected by content, entries resolved',
      () async {
    final playlist = await service().loadFromUrl(base.replace(path: '/list'));
    expect(playlist.kind, PlaylistKind.catalog);
    expect(playlist.entries, hasLength(2));
    expect(playlist.entries.first.url.path, '/song.mp3');
    expect(playlist.entries.first.group, 'Sea');
    expect(playlist.groups, containsAll(['Sea', 'Live']));
  });

  test('HTML link refused plainly', () async {
    expect(
      () => service().loadFromUrl(base.replace(path: '/page.html')),
      throwsA(isA<PlaylistServiceException>()),
    );
  });

  test('direct file downloads to temp for library import', () async {
    final entry = PlaylistEntry(
      title: 'Song One',
      url: base.replace(path: '/song.mp3'),
      kind: PlaylistEntryKind.audioFile,
    );
    final downloaded = await service().downloadEntry(entry);
    expect(await downloaded.file.readAsBytes(), [1, 2, 3, 4, 5]);
    expect(downloaded.extension, 'mp3');
    expect(downloaded.isVideo, isFalse);
  });

  test('live HLS download refused, probe says live', () async {
    final entry = PlaylistEntry(
      title: 'Channel',
      url: base.replace(path: '/live.m3u8'),
      kind: PlaylistEntryKind.hlsStream,
    );
    final probe = await service().probeEntry(entry);
    expect(probe.isLive, isTrue);
    expect(
      () => service().downloadEntry(entry),
      throwsA(isA<PlaylistServiceException>()),
    );
  });

  test('local playlist file parsed by content', () async {
    final file = File('${temp.path}/whatever.txt');
    await file.writeAsString('#EXTM3U\n#EXTINF:-1,One\n'
        'https://example.com/one.mp3\n');
    final playlist = await service().loadFromFile(file);
    expect(playlist.entries.single.title, 'One');
  });
}
