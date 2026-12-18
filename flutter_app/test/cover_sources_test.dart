import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/scan_data/cover_sources.dart';

const _musicBrainzFixture = '''
{
  "count": 3,
  "recordings": [
    {
      "id": "rec-1",
      "title": "Voyager",
      "length": 284000,
      "artist-credit": [
        {"name": "Daft Punk", "artist": {"name": "Daft Punk"}}
      ],
      "releases": [
        {"id": "rel-bootleg", "title": "Discovery (bootleg)",
         "status": "Bootleg"},
        {"id": "rel-discovery", "title": "Discovery", "status": "Official"},
        {"id": "rel-discovery-jp", "title": "Discovery", "status": "Official"}
      ]
    },
    {
      "id": "rec-2",
      "title": "One More Time",
      "length": 320000,
      "artist-credit": [
        {"name": "Daft Punk", "joinphrase": " feat. ",
         "artist": {"name": "Daft Punk"}},
        {"name": "Romanthony", "artist": {"name": "Romanthony"}}
      ],
      "releases": [
        {"id": "rel-omt", "title": "Discovery", "status": "Official"}
      ]
    },
    {
      "id": "rec-3",
      "title": "No Releases Here",
      "artist-credit": [{"name": "Nobody"}],
      "releases": []
    }
  ]
}
''';

const _deezerFixture = '''
{
  "data": [
    {
      "title": "Voyager",
      "duration": 284,
      "artist": {"name": "Daft Punk"},
      "album": {
        "title": "Discovery",
        "cover": "https://cdn.example/56.jpg",
        "cover_medium": "https://cdn.example/250.jpg",
        "cover_big": "https://cdn.example/500.jpg",
        "cover_xl": "https://cdn.example/1000.jpg"
      }
    },
    {
      "title": "Coverless",
      "duration": 100,
      "artist": {"name": "Someone"},
      "album": {"title": "No Art"}
    },
    {
      "title": "Medium Only",
      "duration": 0,
      "artist": {"name": "Someone Else"},
      "album": {"title": "Small", "cover_medium": "https://cdn.example/m.jpg"}
    }
  ],
  "total": 3
}
''';

SafeFetchResult _result(String body, Uri uri) =>
    SafeFetchResult(bytes: utf8.encode(body), finalUrl: uri);

void main() {
  group('parseMusicBrainz', () {
    test('parses recordings, official releases first, front-500 URLs', () {
      final candidates = parseMusicBrainz(_musicBrainzFixture);
      // 3 releases for Voyager + 1 for One More Time; the
      // release-less recording contributes nothing.
      expect(candidates, hasLength(4));
      final voyager = candidates.first;
      expect(voyager.title, 'Voyager');
      expect(voyager.artist, 'Daft Punk');
      expect(voyager.album, 'Discovery');
      expect(voyager.durationSeconds, 284);
      expect(voyager.source, 'musicbrainz');
      expect(voyager.score, 0);
      expect(
        voyager.coverUrl,
        'https://coverartarchive.org/release/rel-discovery/front-500',
      );
    });

    test('joins artist credit with joinphrase', () {
      final candidates = parseMusicBrainz(_musicBrainzFixture);
      final omt = candidates.firstWhere((c) => c.title == 'One More Time');
      expect(omt.artist, 'Daft Punk feat. Romanthony');
      expect(omt.durationSeconds, 320);
    });

    test('malformed input yields empty, never throws', () {
      expect(parseMusicBrainz('not json'), isEmpty);
      expect(parseMusicBrainz('[]'), isEmpty);
      expect(parseMusicBrainz('{"recordings": 42}'), isEmpty);
      expect(parseMusicBrainz(''), isEmpty);
    });
  });

  group('parseDeezer', () {
    test('prefers cover_big, skips coverless, zero duration is null', () {
      final candidates = parseDeezer(_deezerFixture);
      expect(candidates, hasLength(2));
      final voyager = candidates.first;
      expect(voyager.title, 'Voyager');
      expect(voyager.artist, 'Daft Punk');
      expect(voyager.album, 'Discovery');
      expect(voyager.durationSeconds, 284);
      expect(voyager.coverUrl, 'https://cdn.example/500.jpg');
      expect(voyager.source, 'deezer');
      expect(voyager.score, 0);
      expect(candidates.last.coverUrl, 'https://cdn.example/m.jpg');
      expect(candidates.last.durationSeconds, isNull);
    });

    test('malformed input yields empty, never throws', () {
      expect(parseDeezer('nope'), isEmpty);
      expect(parseDeezer('{"data": {}}'), isEmpty);
      expect(parseDeezer('{"error": {"code": 4}}'), isEmpty);
    });
  });

  group('cleanForSearch', () {
    test('strips track number, brackets, extension, junk', () {
      expect(
        CoverSearchService.cleanForSearch(
          '01 - Daft Punk - Voyager (Official Audio) [4K].mp3',
        ),
        'Daft Punk Voyager',
      );
      expect(
        CoverSearchService.cleanForSearch(
          '03.Artist_-_Title_[Official_Video].flac',
        ),
        'Artist Title',
      );
    });

    test('strips feat, remaster, official video phrases', () {
      expect(
        CoverSearchService.cleanForSearch(
          'Song feat. Someone (Remastered 2011)',
        ),
        'Song',
      );
      expect(
        CoverSearchService.cleanForSearch('Song - Remastered 2011'),
        'Song',
      );
      expect(
        CoverSearchService.cleanForSearch('Song Official Music Video HD'),
        'Song',
      );
      expect(
        CoverSearchService.cleanForSearch('Song (feat. X) [Lyrics]'),
        'Song',
      );
    });

    test('keeps real titles intact', () {
      expect(CoverSearchService.cleanForSearch('Voyager'), 'Voyager');
      expect(CoverSearchService.cleanForSearch('7 Years'), '7 Years');
      expect(
        CoverSearchService.cleanForSearch('01 Voyager'),
        'Voyager',
      );
      expect(CoverSearchService.cleanForSearch(''), '');
    });
  });

  group('scoreCandidate', () {
    const query = CoverQuery(
      title: 'Voyager',
      artist: 'Daft Punk',
      album: 'Discovery',
      durationSeconds: 284,
    );

    test('exact match scores 100', () {
      expect(
        CoverSearchService.scoreCandidate(
          query,
          title: 'Voyager',
          artist: 'Daft Punk',
          album: 'Discovery',
          duration: 284,
        ),
        100,
      );
    });

    test('junk/case/diacritics do not hurt an exact match', () {
      expect(
        CoverSearchService.scoreCandidate(
          query,
          title: 'voyager (official audio)',
          artist: 'DAFT PUNK',
          album: 'Discovery [Remastered]',
          duration: 286,
        ),
        100,
      );
    });

    test('duration: ±3s full, tapers, 0 at ±30s', () {
      int scoreFor(int duration) => CoverSearchService.scoreCandidate(
            query,
            title: 'Voyager',
            artist: 'Daft Punk',
            album: 'Discovery',
            duration: duration,
          );
      expect(scoreFor(287), 100); // +3s still full
      expect(scoreFor(281), 100); // -3s still full
      expect(scoreFor(300), inInclusiveRange(92, 94));
      expect(scoreFor(314), 85);
      expect(scoreFor(400), 85);
    });

    test('unknown duration and empty query fields score 0 for them', () {
      expect(
        CoverSearchService.scoreCandidate(
          query,
          title: 'Voyager',
          artist: 'Daft Punk',
          album: 'Discovery',
        ),
        100, // duration unknown: renormalized over known evidence
      );
      const bare = CoverQuery(title: 'Voyager');
      expect(
        CoverSearchService.scoreCandidate(
          bare,
          title: 'Voyager',
          artist: 'Daft Punk',
          album: 'Discovery',
          duration: 284,
        ),
        100, // title-only exact match no longer caps at 40
      );
    });

    test('typo still scores high; unrelated scores low', () {
      final typo = CoverSearchService.scoreCandidate(
        query,
        title: 'Voyageur',
        artist: 'Daft Punk',
        album: 'Discovery',
        duration: 284,
      );
      expect(typo, greaterThan(85));

      final unrelated = CoverSearchService.scoreCandidate(
        query,
        title: 'Completely Different Song',
        artist: 'Another Artist Entirely',
        album: 'Other Album',
        duration: 120,
      );
      expect(unrelated, lessThan(30));
    });

    test('right title, wrong artist lands in the middle', () {
      final score = CoverSearchService.scoreCandidate(
        query,
        title: 'Voyager',
        artist: 'Some Cover Band',
        album: 'Tribute',
        duration: 284,
      );
      expect(score, inInclusiveRange(50, 70));
    });
  });

  group('MusicBrainzCoverSource throttle', () {
    test('serializes at <=1 req/s with descriptive UA', () async {
      var now = DateTime(2026, 12, 17, 12);
      final sleeps = <Duration>[];
      final requests = <Uri>[];
      final userAgents = <String?>[];

      final source = MusicBrainzCoverSource(
        fetch: (uri, {headers = const {}, maxBytes = 0}) async {
          requests.add(uri);
          userAgents.add(headers['User-Agent']);
          return _result(_musicBrainzFixture, uri);
        },
        sleeper: (duration) async {
          sleeps.add(duration);
          now = now.add(duration);
        },
        clock: () => now,
      );

      const q = CoverQuery(title: 'Voyager', artist: 'Daft Punk');
      final results = await Future.wait([
        source.search(q),
        source.search(q),
        source.search(q),
      ]);

      expect(results.every((r) => r.length == 4), isTrue);
      expect(requests, hasLength(3));
      // First request immediate; 2nd and 3rd each wait a full second.
      expect(sleeps, [const Duration(seconds: 1), const Duration(seconds: 1)]);
      expect(userAgents, everyElement('Btmus/4.0 (by Taboubi Ahmed)'));
      expect(requests.first.host, 'musicbrainz.org');
      expect(
        requests.first.queryParameters['query'],
        'recording:(Voyager) AND artist:(Daft Punk)',
      );
      expect(requests.first.queryParameters['fmt'], 'json');
    });

    test('empty cleaned title makes no request', () async {
      var calls = 0;
      final source = MusicBrainzCoverSource(
        fetch: (uri, {headers = const {}, maxBytes = 0}) async {
          calls++;
          return _result(_musicBrainzFixture, uri);
        },
      );
      expect(
          await source.search(const CoverQuery(title: '[Official]')), isEmpty);
      expect(calls, 0);
    });
  });

  group('DeezerCoverSource', () {
    test('builds loose query with UA', () async {
      Uri? seen;
      String? ua;
      final source = DeezerCoverSource(
        fetch: (uri, {headers = const {}, maxBytes = 0}) async {
          seen = uri;
          ua = headers['User-Agent'];
          return _result(_deezerFixture, uri);
        },
      );
      final candidates = await source.search(const CoverQuery(
        title: 'Voyager',
        artist: 'Daft Punk',
        album: 'Discovery',
      ));
      expect(candidates, hasLength(2));
      expect(seen!.host, 'api.deezer.com');
      expect(
        seen!.queryParameters['q'],
        'Daft Punk Voyager',
      );
      expect(ua, 'Btmus/4.0 (by Taboubi Ahmed)');
    });
  });

  group('CoverSearchService.search', () {
    test('merges, scores, sorts desc, dedups by cover URL', () async {
      const query = CoverQuery(
        title: 'Voyager',
        artist: 'Daft Punk',
        album: 'Discovery',
        durationSeconds: 284,
      );
      final service = CoverSearchService(sources: [
        _FakeSource([
          const CoverCandidate(
            title: 'Voyager',
            artist: 'Daft Punk',
            album: 'Discovery',
            durationSeconds: 284,
            coverUrl: 'https://img.example/shared.jpg',
            source: 'musicbrainz',
          ),
          const CoverCandidate(
            title: 'Unrelated',
            artist: 'Nobody',
            album: 'Nothing',
            durationSeconds: 60,
            coverUrl: 'https://img.example/other.jpg',
            source: 'musicbrainz',
          ),
        ]),
        _FakeSource([
          // Same URL as the MusicBrainz hit, weaker metadata:
          // dedup must keep the higher-scored copy.
          const CoverCandidate(
            title: 'Voyager',
            artist: 'Wrong Artist',
            album: 'Wrong',
            durationSeconds: 284,
            coverUrl: 'https://img.example/shared.jpg',
            source: 'deezer',
          ),
          const CoverCandidate(
            title: 'Voyager',
            artist: 'Daft Punk',
            album: 'Discovery',
            durationSeconds: 285,
            coverUrl: 'https://img.example/deezer.jpg',
            source: 'deezer',
          ),
        ]),
      ]);

      final results = await service.search(query);
      expect(results, hasLength(3));
      expect(results.first.coverUrl, 'https://img.example/deezer.jpg');
      expect(results.first.score, 100);
      expect(results[1].coverUrl, 'https://img.example/shared.jpg');
      expect(results[1].source, 'musicbrainz');
      expect(results.last.coverUrl, 'https://img.example/other.jpg');
      final scores = results.map((c) => c.score).toList();
      expect(scores, orderedEquals([...scores]..sort((a, b) => b - a)));
    });

    test('a failing source does not sink the other', () async {
      final service = CoverSearchService(sources: [
        _FakeSource(const [], error: StateError('boom')),
        _FakeSource([
          const CoverCandidate(
            title: 'Voyager',
            artist: 'Daft Punk',
            album: 'Discovery',
            coverUrl: 'https://img.example/a.jpg',
            source: 'deezer',
          ),
        ]),
      ]);
      final results = await service.search(const CoverQuery(title: 'Voyager'));
      expect(results, hasLength(1));
    });
  });

  group('variants + itunes + errors', () {
    test('unknown artist dropped, packed artist split, arabic fold', () {
      expect(coverQueryVariants(const CoverQuery(title: 'Tamer - Song', artist: 'Unknown Artist')).first,
          (title: 'Song', artist: 'Tamer'));
      expect(CoverSearchService.cleanForSearch('Unknown Artist'), '');
      expect(
          CoverSearchService.scoreCandidate(
              const CoverQuery(title: 'أنت عمري', artist: 'Umm Kulthum'),
              title: 'انت عمري', artist: 'Umm Kulthum'),
          100);
    });
    test('parseItunes upgrades artwork', () {
      final r = parseItunes('{"results":[{"trackName":"180 Darga","artistName":"Tamer Hosny","collectionName":"X","trackTimeMillis":200000,"artworkUrl100":"https://is1.example/100x100bb.jpg"}]}');
      expect(r.single.coverUrl, contains('600x600'));
      expect(r.single.durationSeconds, 200);
    });
    test('failed sources reported', () async {
      final svc = CoverSearchService(sources: [
        _FakeSource(const [], error: StateError('503')),
        _FakeSource(const [], error: StateError('down')),
      ]);
      final r = await svc.searchDetailed(const CoverQuery(title: 'X'));
      expect(r.candidates, isEmpty);
      expect(r.failedSources, hasLength(2));
    });
    test('deezer loose variant finds arabic after strict zero', () async {
      final seen = <String>[];
      final src = DeezerCoverSource(fetch: (uri, {headers = const {}, maxBytes = 0}) async {
        seen.add(uri.queryParameters['q']!);
        return _result(seen.length == 1 ? '{"data":[]}' : _deezerFixture, uri);
      });
      final r = await src.search(const CoverQuery(title: 'Voyager', artist: 'Daft Punk'));
      expect(seen, ['Daft Punk Voyager', 'Voyager']);
      expect(r, isNotEmpty);
    });
  });

  group('downloadCover', () {
    const candidate = CoverCandidate(
      title: 'Voyager',
      artist: 'Daft Punk',
      album: 'Discovery',
      coverUrl: 'https://coverartarchive.org/release/x/front-500',
      source: 'musicbrainz',
    );

    CoverSearchService serviceReturning(List<int> bytes,
        {void Function(int maxBytes)? onMaxBytes}) {
      return CoverSearchService(
        sources: const [],
        fetch: (uri, {headers = const {}, maxBytes = 0}) async {
          onMaxBytes?.call(maxBytes);
          expect(headers['User-Agent'], 'Btmus/4.0 (by Taboubi Ahmed)');
          return SafeFetchResult(bytes: bytes, finalUrl: uri);
        },
      );
    }

    test('accepts valid PNG, reports mime from magic bytes', () async {
      int? cap;
      final service =
          serviceReturning(_pngBytes(500, 500), onMaxBytes: (m) => cap = m);
      final cover = await service.downloadCover(candidate);
      expect(cover.mimeType, 'image/png');
      expect(cover.bytes, isA<Uint8List>());
      expect(cap, 500 * 1024);
    });

    test('accepts valid JPEG (SOF0 after APP0)', () async {
      final service = serviceReturning(_jpegBytes(500, 480));
      final cover = await service.downloadCover(candidate);
      expect(cover.mimeType, 'image/jpeg');
    });

    test('rejects dimensions over 1200', () async {
      await expectLater(
        serviceReturning(_pngBytes(2000, 500)).downloadCover(candidate),
        throwsFormatException,
      );
      await expectLater(
        serviceReturning(_jpegBytes(500, 1201)).downloadCover(candidate),
        throwsFormatException,
      );
      // Exactly 1200 is allowed.
      final ok = await serviceReturning(_pngBytes(1200, 1200))
          .downloadCover(candidate);
      expect(ok.mimeType, 'image/png');
    });

    test('rejects non-JPEG/PNG magic and truncated headers', () async {
      final gif = [...'GIF89a'.codeUnits, ...List.filled(20, 0)];
      await expectLater(
        serviceReturning(gif).downloadCover(candidate),
        throwsFormatException,
      );
      await expectLater(
        serviceReturning([0x89, 0x50, 0x4E]).downloadCover(candidate),
        throwsFormatException,
      );
      // JPEG SOI + SOS with no frame header.
      await expectLater(
        serviceReturning([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x08, 1, 1])
            .downloadCover(candidate),
        throwsFormatException,
      );
    });

    test('rejects body over the 500KB cap even if fetcher returns it',
        () async {
      final big = _pngBytes(500, 500, totalLength: 500 * 1024 + 1);
      await expectLater(
        serviceReturning(big).downloadCover(candidate),
        throwsFormatException,
      );
    });
  });
}

class _FakeSource implements CoverSource {
  _FakeSource(this.candidates, {this.error});
  @override
  String get name => 'Fake';

  final List<CoverCandidate> candidates;
  final Object? error;

  @override
  Future<List<CoverCandidate>> search(CoverQuery query) async {
    if (error != null) throw error!;
    return candidates;
  }
}

/// Minimal PNG: signature + IHDR with the given dimensions.
List<int> _pngBytes(int width, int height, {int? totalLength}) {
  final bytes = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add([0, 0, 0, 13]) // IHDR length
    ..add('IHDR'.codeUnits)
    ..add(_uint32(width))
    ..add(_uint32(height))
    ..add(
        [8, 2, 0, 0, 0]); // depth, colour type, compression, filter, interlace
  final result = bytes.toBytes().toList();
  if (totalLength != null && totalLength > result.length) {
    result.addAll(List.filled(totalLength - result.length, 0));
  }
  return result;
}

List<int> _uint32(int value) => [
      (value >> 24) & 0xFF,
      (value >> 16) & 0xFF,
      (value >> 8) & 0xFF,
      value & 0xFF
    ];

/// Minimal JPEG: SOI, APP0 (JFIF), SOF0 with the given dimensions.
List<int> _jpegBytes(int width, int height) {
  return [
    0xFF, 0xD8, // SOI
    0xFF, 0xE0, 0x00, 0x10, // APP0, length 16
    ...'JFIF'.codeUnits, 0x00, 1, 1, 0, 0, 1, 0, 1, 0, 0,
    0xFF, 0xC0, 0x00, 0x11, // SOF0, length 17
    8, // precision
    (height >> 8) & 0xFF, height & 0xFF,
    (width >> 8) & 0xFF, width & 0xFF,
    3, // components
    1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1,
    0xFF, 0xD9, // EOI
  ];
}
