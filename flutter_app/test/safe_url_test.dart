import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/networking/safe_url.dart';

void main() {
  group('SafeUrl.validate', () {
    test('accepts public http/https and strips fragment + trailing dot', () {
      expect(
        SafeUrl.parseAndValidate('https://Example.COM./list.m3u#frag')
            .toString(),
        'https://example.com/list.m3u',
      );
      expect(
        SafeUrl.validate(Uri.parse('http://8.8.8.8/x.mp3')).host,
        '8.8.8.8',
      );
      // Just outside the blocked ranges.
      for (final ok in [
        'http://100.128.0.1/x', // outside CGNAT 100.64/10
        'http://172.32.0.1/x', // outside 172.16/12
        'http://198.20.0.1/x', // outside 198.18/15
        'http://[2606:4700:4700::1111]/x',
        'http://[::ffff:8.8.8.8]/x', // mapped public IPv4
      ]) {
        expect(() => SafeUrl.parseAndValidate(ok), returnsNormally, reason: ok);
      }
    });

    test('rejects scheme, userinfo, missing host, bad port, spaces', () {
      for (final bad in [
        'file:///etc/passwd',
        'ftp://example.com/x',
        'example.com/list.m3u', // schemeless: rejected, not upgraded
        '//example.com/list.m3u',
        'https://user:pass@example.com/x',
        'https://user@example.com/x',
        'https:///path-only',
        'https://example.com:99999/x',
        'https://exa mple.com/x',
        '',
      ]) {
        expect(
          () => SafeUrl.parseAndValidate(bad),
          throwsA(isA<SafeUrlException>()),
          reason: bad,
        );
      }
    });

    test('rejects localhost / .local / .internal / single-label names', () {
      for (final bad in [
        'http://localhost/x',
        'http://localhost:8080/x',
        'http://api.localhost/x',
        'http://nas.local/x',
        'http://db.internal/x',
        'http://router.home.arpa/x',
        'http://nas/x',
        'http://router/x',
      ]) {
        expect(
          () => SafeUrl.parseAndValidate(bad),
          throwsA(isA<SafeUrlException>()),
          reason: bad,
        );
      }
    });

    test('rejects private/loopback/link-local/CGNAT/reserved IPv4', () {
      for (final ip in [
        '127.0.0.1', '127.5.0.9', '10.0.0.1', '192.168.1.1',
        '172.16.0.1', '172.31.255.1', '169.254.1.1', '100.64.0.1',
        '100.127.0.1', '192.0.0.1', '198.18.0.1', '198.19.0.1',
        '192.0.2.1', '198.51.100.1', '203.0.113.1', // documentation
        '224.0.0.1', '239.1.1.1', // multicast
        '240.0.0.1', '255.255.255.255', '0.0.0.0', '0.1.2.3',
        '127.0.0.1.', // trailing dot does not sneak past
      ]) {
        expect(
          () => SafeUrl.parseAndValidate('http://$ip/x'),
          throwsA(isA<SafeUrlException>()),
          reason: ip,
        );
        expect(SafeUrl.isBlockedHost(ip), isTrue, reason: ip);
      }
    });

    test('rejects inet_aton spellings of loopback', () {
      for (final host in ['2130706433', '0x7f000001', '127.1', '0177.0.0.1']) {
        expect(
          () => SafeUrl.parseAndValidate('http://$host/x'),
          throwsA(isA<SafeUrlException>()),
          reason: host,
        );
      }
    });

    test('rejects blocked IPv6 incl. IPv4-mapped', () {
      for (final ip in [
        '::1',
        '::',
        'fe80::1',
        'febf::1',
        'fd00::1',
        'fc12:3456::1',
        'ff02::1',
        '2001:db8::1',
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '0:0:0:0:0:ffff:7f00:1',
        '64:ff9b::a00:1',
        '2002:7f00:1::1',
      ]) {
        expect(
          () => SafeUrl.parseAndValidate('http://[$ip]/x'),
          throwsA(isA<SafeUrlException>()),
          reason: ip,
        );
      }
    });

    test('isBlockedIp direct', () {
      expect(SafeUrl.isBlockedIp(InternetAddress('192.168.0.1')), isTrue);
      expect(SafeUrl.isBlockedIp(InternetAddress('8.8.4.4')), isFalse);
      expect(SafeUrl.isBlockedIp(InternetAddress('::1')), isTrue);
      expect(
        SafeUrl.isBlockedIp(InternetAddress('2606:4700:4700::1001')),
        isFalse,
      );
    });

    test('resolveAndValidate: literal public passes, private throws', () async {
      await SafeUrl.resolveAndValidate(Uri.parse('http://8.8.8.8/x'));
      await expectLater(
        SafeUrl.resolveAndValidate(Uri.parse('http://127.0.0.1/x')),
        throwsA(isA<SafeUrlException>()),
      );
      await expectLater(
        SafeUrl.resolveAndValidate(Uri.parse('http://localhost/x')),
        throwsA(isA<SafeUrlException>()),
      );
    });
  });

  group('SafeFetcher (local server, validator bypassed in tests only)', () {
    late HttpServer server;
    late Uri base;
    final sockets = <StreamSubscription<dynamic>>[];

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      sockets.add(
        server.listen((request) async {
          final path = request.uri.path;
          final response = request.response;
          try {
            switch (path) {
              case '/ok':
                response.headers.contentType =
                    ContentType('application', 'vnd.apple.mpegurl');
                response.write('#EXTM3U\n');
              case '/redirect':
                response.statusCode = HttpStatus.found;
                response.headers.set(HttpHeaders.locationHeader, '/ok');
              case '/redirect-private':
                response.statusCode = HttpStatus.found;
                response.headers.set(
                  HttpHeaders.locationHeader,
                  'http://10.0.0.1/secret',
                );
              case '/redirect-file':
                response.statusCode = HttpStatus.found;
                response.headers.set(
                  HttpHeaders.locationHeader,
                  'file:///etc/passwd',
                );
              case '/loop':
                response.statusCode = HttpStatus.found;
                response.headers.set(HttpHeaders.locationHeader, '/loop');
              case '/big':
                response.add(List.filled(100000, 65));
              case '/file':
                response.bufferOutput = false;
                response.contentLength = 5000;
                for (var i = 0; i < 5; i++) {
                  response.add(List.filled(1000, i));
                  await response.flush();
                }
              case '/drip':
                // Without this HttpServer buffers until close and the
                // first chunk never reaches the client to cancel on.
                response.bufferOutput = false;
                response.add(List.filled(100, 1));
                await response.flush();
                await Future<void>.delayed(const Duration(seconds: 30));
                response.add(List.filled(100, 2));
              case '/hang':
                await Future<void>.delayed(const Duration(seconds: 30));
                response.write('late');
              default:
                response.statusCode = HttpStatus.notFound;
                response.write('nope');
            }
          } catch (_) {
            // Client went away mid-response (cap/cancel/timeout tests).
          } finally {
            try {
              await response.close();
            } catch (_) {}
          }
        }),
      );
    });

    tearDown(() async {
      for (final sub in sockets) {
        await sub.cancel();
      }
      sockets.clear();
      await server.close(force: true);
    });

    SafeFetcher testFetcher({
      Future<void> Function(Uri)? dnsValidator,
    }) =>
        SafeFetcher(dnsValidator: dnsValidator ?? (_) async {});

    test('fetch returns bytes, finalUrl and contentType', () async {
      final result = await testFetcher().fetch(base.replace(path: '/ok'));
      expect(utf8.decode(result.bytes), '#EXTM3U\n');
      expect(result.finalUrl.path, '/ok');
      expect(result.contentType, 'application/vnd.apple.mpegurl');
    });

    test('fetch follows redirect and validates every hop', () async {
      final hops = <Uri>[];
      final fetcher = testFetcher(
        dnsValidator: (uri) async => hops.add(uri),
      );
      final result = await fetcher.fetch(base.replace(path: '/redirect'));
      expect(result.finalUrl.path, '/ok');
      expect(hops.map((u) => u.path), ['/redirect', '/ok']);
    });

    test('redirect to private literal is rejected at that hop', () async {
      // Test validator: allow only this test server, apply the real
      // literal/name policy to everything else (what the default
      // validator does, minus DNS for 127.0.0.1).
      final fetcher = testFetcher(
        dnsValidator: (uri) async {
          if (uri.host == '127.0.0.1' && uri.port == server.port) return;
          SafeUrl.validate(uri);
        },
      );
      await expectLater(
        fetcher.fetch(base.replace(path: '/redirect-private')),
        throwsA(isA<SafeUrlException>()),
      );
    });

    test('redirect to file:// is rejected even with bypassed validator',
        () async {
      await expectLater(
        testFetcher().fetch(base.replace(path: '/redirect-file')),
        throwsA(isA<SafeUrlException>()),
      );
    });

    test('redirect loop stops at maxRedirects', () async {
      await expectLater(
        testFetcher().fetch(base.replace(path: '/loop')),
        throwsA(
          isA<SafeUrlException>().having(
            (e) => e.message,
            'message',
            contains('Too many redirects'),
          ),
        ),
      );
    });

    test('non-200 throws', () async {
      await expectLater(
        testFetcher().fetch(base.replace(path: '/missing')),
        throwsA(isA<SafeUrlException>()),
      );
    });

    test('size cap enforced while streaming', () async {
      await expectLater(
        testFetcher().fetch(base.replace(path: '/big'), maxBytes: 10000),
        throwsA(isA<SafeUrlException>()),
      );
    });

    test('timeout bounds a hanging response', () async {
      await expectLater(
        testFetcher().fetch(
          base.replace(path: '/hang'),
          timeout: const Duration(milliseconds: 300),
        ),
        throwsA(isA<SafeUrlException>()),
      );
    });

    test('downloadToFile writes file and reports progress', () async {
      final dir = await Directory.systemTemp.createTemp('btmu_safe_url');
      addTearDown(() => dir.delete(recursive: true));
      final out = File('${dir.path}/nested/song.mp3');
      final progress = <(int, int?)>[];
      final total = await testFetcher().downloadToFile(
        base.replace(path: '/file'),
        out,
        maxBytes: 100000,
        onProgress: (received, total) => progress.add((received, total)),
      );
      expect(total, 5000);
      expect(await out.length(), 5000);
      expect(progress, isNotEmpty);
      expect(progress.last, (5000, 5000));
      for (var i = 1; i < progress.length; i++) {
        expect(progress[i].$1, greaterThan(progress[i - 1].$1));
      }
      // No .part left behind.
      final leftovers =
          await out.parent.list().where((e) => e.path.contains('.part')).length;
      expect(leftovers, 0);
    });

    test('downloadToFile over cap deletes the partial', () async {
      final dir = await Directory.systemTemp.createTemp('btmu_safe_url');
      addTearDown(() => dir.delete(recursive: true));
      final out = File('${dir.path}/big.bin');
      await expectLater(
        testFetcher().downloadToFile(
          base.replace(path: '/big'),
          out,
          maxBytes: 10000,
        ),
        throwsA(isA<SafeUrlException>()),
      );
      expect(await out.exists(), isFalse);
      expect(await dir.list().length, 0);
    });

    test('cancel mid-download deletes the partial', () async {
      final dir = await Directory.systemTemp.createTemp('btmu_safe_url');
      addTearDown(() => dir.delete(recursive: true));
      final out = File('${dir.path}/drip.bin');
      final token = SafeCancelToken();
      final future = testFetcher().downloadToFile(
        base.replace(path: '/drip'),
        out,
        maxBytes: 100000,
        cancelToken: token,
        onProgress: (received, _) {
          if (received > 0) token.cancel();
        },
      );
      await expectLater(future, throwsA(isA<SafeUrlException>()));
      expect(token.isCancelled, isTrue);
      expect(await out.exists(), isFalse);
      expect(await dir.list().length, 0);
    });
  });
}
