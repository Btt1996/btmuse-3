import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/provider/provider_service.dart';
import 'package:btmu/features/provider/provider_store.dart';

/// Local fixture provider server: all three modes + manifest-less
/// variants + auth. Loopback only via injected test validator.
void main() {
  late HttpServer server;
  late Uri base;
  final seenAuth = <String, String?>{};
  final audio = List<int>.generate(2048, (i) => i % 251);

  ProviderService service() => ProviderService(
        fetcher: SafeFetcher(dnsValidator: (_) async {}),
        urlValidator: (u) => u.host == '127.0.0.1' ? u : SafeUrl.validate(u),
        tempDir: () async => Directory.systemTemp,
      );

  ConnectedProvider connected(ProviderManifest m) => ConnectedProvider(
        id: '${m.id}@${base.host}',
        name: m.name,
        baseUrl: base,
        manifest: m,
        createdAtMs: 1,
        lastUsedAtMs: 1,
      );

  setUpAll(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}');
    server.listen((req) async {
      final path = req.uri.path;
      seenAuth[path] = req.headers.value('authorization');
      void json(Object? body, [int status = 200]) {
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
        req.response.close();
      }

      switch (path) {
        case '/search-provider/btmus/provider.json':
          json({
            'btmusProvider': 1,
            'id': 'sea-search',
            'name': 'Sea Search',
            'mode': 'search',
            'search': {'path': '/search-provider/search?q={query}&page={page}'},
            'hosts': ['127.0.0.1'],
          });
        case '/search-provider/search':
          final q = req.uri.queryParameters['q'] ?? '';
          json({
            'items': [
              {
                'id': 's1',
                'title': 'Midnight $q',
                'artist': 'Charbon',
                'format': 'mp3',
                'downloadUrl': '/audio/midnight.mp3',
                'sizeBytes': audio.length,
              },
              {
                'id': 'evil',
                'title': 'LAN song',
                'downloadUrl': 'http://192.168.1.5/secret.mp3',
              },
            ],
            'nextPage': null,
          });
        case '/files-provider/btmus/provider.json':
          json({
            'btmusProvider': 1,
            'id': 'sea-files',
            'name': 'Sea Files',
            'mode': 'files',
            'files': {'path': '/files-provider/files'},
          });
        case '/files-provider/files':
          json({
            'items': [
              {'id': 'f1', 'title': 'Terracotta Sky', 'downloadUrl': '/audio/sky.mp3'},
              {'id': 'f2', 'title': 'Blue Hour', 'downloadUrl': '/audio/blue.mp3'},
            ],
          });
        case '/link-provider/btmus/provider.json':
          json({
            'btmusProvider': 1,
            'id': 'sea-link',
            'name': 'Sea Link',
            'mode': 'link',
            'resolve': {
              'path': '/link-provider/resolve',
              'method': 'POST',
              'body': {'url': '{url}'},
            },
            'linkPrompt': 'Paste a playlist link to download from.',
          });
        case '/link-provider/resolve':
          final body = await utf8.decoder.bind(req).join();
          final url = (jsonDecode(body) as Map)['url'];
          json({
            'items': [
              {
                'id': 'r1',
                'title': 'From $url',
                'downloadUrl': '/audio/resolved.mp3',
              },
            ],
          });
        case '/auth-provider/btmus/provider.json':
          json({
            'btmusProvider': 1,
            'id': 'sea-auth',
            'name': 'Sea Auth',
            'mode': 'search',
            'search': {'path': '/auth-provider/search?q={query}'},
            'auth': {'type': 'token', 'label': 'Your sea token'},
          });
        case '/auth-provider/search':
          if (req.headers.value('authorization') != 'Bearer s3cret') {
            json({'error': 'unauthorized'}, 401);
          } else {
            json({
              'items': [
                {'id': 'a1', 'title': 'Secret Song', 'downloadUrl': '/audio/secret.mp3'},
              ],
            });
          }
        case '/plain-list':
          json([
            {'title': 'Plain One', 'url': '/audio/plain.mp3'},
          ]);
        case '/plain.m3u':
          req.response
            ..headers.contentType = ContentType('audio', 'mpegurl')
            ..write('#EXTM3U\n#EXTINF:-1,Harbour Song\n/audio/harbour.mp3\n');
          await req.response.close();
        case '/index.html':
          req.response
            ..headers.contentType = ContentType.html
            ..write('<html><a href="/audio/indexed-song.mp3">song</a>'
                '<a href="/about">about</a></html>');
          await req.response.close();
        case '/needs-url':
          json({'needsUrl': true, 'prompt': 'Give me a playlist link'});
        case '/mystery':
          json({'hello': 'world'});
        default:
          if (path.startsWith('/audio/')) {
            req.response
              ..headers.contentType = ContentType('audio', 'mpeg')
              ..add(audio);
            await req.response.close();
          } else {
            json({'error': 'not found'}, 404);
          }
      }
    });
  });

  tearDownAll(() => server.close(force: true));

  test('mode 1 search: manifest detected, search, unsafe item skipped',
      () async {
    final probe = await service().probe(base.replace(path: '/search-provider'));
    expect(probe, isA<ProviderDetected>());
    final detected = probe as ProviderDetected;
    expect(detected.manifest.mode, ProviderMode.search);
    final page = await service()
        .search(connected(detected.manifest), 'sea');
    expect(page.items.single.title, 'Midnight sea');
    expect(page.skippedUnsafe, 1); // LAN downloadUrl dropped
  });

  test('mode 2 files: manifest + initial items shown directly', () async {
    final probe = await service().probe(base.replace(path: '/files-provider'));
    final detected = probe as ProviderDetected;
    expect(detected.manifest.mode, ProviderMode.files);
    expect(detected.initialItems!.items.length, 2);
  });

  test('mode 3 link: second link resolves to files', () async {
    final probe = await service().probe(base.replace(path: '/link-provider'));
    final detected = probe as ProviderDetected;
    expect(detected.manifest.mode, ProviderMode.link);
    final page = await service().resolveLink(
        connected(detected.manifest), 'https://example.com/playlist');
    expect(page.items.single.title,
        'From https://example.com/playlist');
  });

  test('manifest-less JSON list, M3U and HTML index are files mode',
      () async {
    for (final path in ['/plain-list', '/plain.m3u', '/index.html']) {
      final probe = await service().probe(base.replace(path: path));
      final detected = probe as ProviderDetected;
      expect(detected.manifest.mode, ProviderMode.files, reason: path);
      expect(detected.initialItems!.items, isNotEmpty, reason: path);
    }
  });

  test('needsUrl body is link mode; mystery JSON is ambiguous', () async {
    final link = await service().probe(base.replace(path: '/needs-url'));
    expect((link as ProviderDetected).manifest.mode, ProviderMode.link);
    final mystery = await service().probe(base.replace(path: '/mystery'));
    expect(mystery, isA<ProviderAmbiguous>());
  });

  test('auth: needs credential first, then token only to provider host',
      () async {
    final probe = await service().probe(base.replace(path: '/auth-provider'));
    expect(probe, isA<ProviderNeedsAuth>());
    final manifest = (probe as ProviderNeedsAuth).manifest;
    final page = await service().search(connected(manifest), 'x',
        credential: 's3cret');
    expect(page.items.single.title, 'Secret Song');
    expect(seenAuth['/auth-provider/search'], 'Bearer s3cret');
    // No credential -> provider 401 surfaces, nothing faked.
    expect(
      () => service().search(connected(manifest), 'x'),
      throwsA(isA<ProviderException>()),
    );
  });

  test('download to temp + undeclared host needs confirmation', () async {
    final manifest = ProviderManifest(
      id: 'sea-files',
      name: 'Sea Files',
      mode: ProviderMode.files,
      filesPath: '/files-provider/files',
    );
    final item = ProviderItem(
      id: 'f1',
      title: 'Terracotta Sky',
      downloadUrl: base.replace(path: '/audio/sky.mp3'),
    );
    final file = await service().downloadItem(connected(manifest), item);
    expect(await file.length(), audio.length);
    await file.delete();

    final foreign = ProviderItem(
      id: 'x',
      title: 'Foreign',
      downloadUrl: Uri.parse('https://cdn.other.example/song.mp3'),
    );
    expect(
      () => service().downloadItem(connected(manifest), foreign),
      throwsA(isA<ProviderHostConfirmation>()),
    );
  });

  test('SafeUrl: production validator rejects LAN provider link', () {
    final prod = ProviderService();
    expect(() => prod.normalizeLink('http://192.168.1.5/provider'),
        throwsA(isA<ProviderException>()));
    expect(prod.normalizeLink('provider.example').scheme, 'https');
  });

  test('history persistence, reconnect order, disconnect removes credential',
      () async {
    final store = InMemoryProviderStore();
    ConnectedProvider make(String id, int used) => ConnectedProvider(
          id: id,
          name: id,
          baseUrl: Uri.parse('https://$id.example'),
          manifest: ProviderManifest(
              id: id, name: id, mode: ProviderMode.search),
          createdAtMs: 1,
          lastUsedAtMs: used,
        );
    await store.upsert(make('alpha', 10));
    await store.upsert(make('beta', 20));
    await store.setCredential('alpha', 's3cr3t-value');
    expect((await store.list()).map((p) => p.id), ['beta', 'alpha']);
    await store.touch('alpha', 30); // reconnect bumps history
    expect((await store.list()).first.id, 'alpha');
    // Row round-trip (what sqflite stores): no credential inside.
    final row = make('alpha', 30).toRow();
    expect(row.toString(), isNot(contains('s3cr3t-value')));
    expect(ConnectedProvider.fromRow(row)!.mode, ProviderMode.search);
    await store.remove('alpha');
    expect(await store.credential('alpha'), isNull);
    expect((await store.list()).single.id, 'beta');
  });

  test('registry searchAll isolates failing providers', () async {
    final store = InMemoryProviderStore([
      ConnectedProvider(
        id: 'sea-search@127.0.0.1',
        name: 'Sea Search',
        baseUrl: base.replace(path: '/search-provider'),
        manifest: const ProviderManifest(
          id: 'sea-search',
          name: 'Sea Search',
          mode: ProviderMode.search,
          searchPath: '/search-provider/search?q={query}',
        ),
        createdAtMs: 1,
        lastUsedAtMs: 2,
      ),
      ConnectedProvider(
        id: 'broken@127.0.0.1',
        name: 'Broken',
        baseUrl: base.replace(path: '/nope'),
        manifest: const ProviderManifest(
          id: 'broken',
          name: 'Broken',
          mode: ProviderMode.search,
          searchPath: '/nope/search?q={query}',
        ),
        createdAtMs: 1,
        lastUsedAtMs: 1,
      ),
    ]);
    final registry = ProviderRegistry(store: store, service: service());
    final results = await registry.searchAll('sea');
    expect(results.length, 1);
    expect(results.values.single.items.single.title, 'Midnight sea');
  });
}
