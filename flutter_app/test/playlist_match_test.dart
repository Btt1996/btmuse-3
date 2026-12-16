import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/import_center/library_matcher.dart';
import 'package:btmu/features/import_center/my_own_video.dart';
import 'package:btmu/features/import_center/playlist_match.dart';
import 'package:btmu/features/videos/video_formats.dart';

// 3.2 Lane A: playlist match is metadata in, owned songs plus a
// missing list out. No network in these tests; the Spotify embed
// parser is fed a synthetic page of the documented-in-code shape.
Track _track(
  String id,
  String title,
  String artist, {
  String sha = '',
  String source = 'local_file',
}) {
  return Track(
    id: id,
    title: title,
    artist: artist,
    album: 'Single',
    durationSeconds: 200,
    localFilePath: '/music/$id.mp3',
    format: 'MP3',
    fileSizeBytes: 1000,
    sha256: sha,
    sourceProvider: source,
    addedAtMs: 0,
  );
}

final _library = [
  _track('1', 'Enta Omri', 'Umm Kulthum', sha: 'aaa'),
  _track('2', 'أنت عمري', 'أم كلثوم', source: 'telegram'),
  _track('3', 'Midnight City', 'M83'),
  _track('4', 'Home', 'Artist One'),
  _track('5', 'Home', 'Artist Two'),
];

void main() {
  group('LibraryMatcher', () {
    test('hash wins over tags', () {
      final t = LibraryMatcher.findInLibrary(
        _library,
        title: 'Something Else',
        artist: 'Nobody',
        sha256: 'aaa',
      );
      expect(t?.id, '1');
    });

    test('case and punctuation do not matter', () {
      expect(
        LibraryMatcher.findInLibrary(
          _library,
          title: 'midnight city!',
          artist: 'm83',
        )?.id,
        '3',
      );
    });

    test('Arabic titles survive normalization and match exactly', () {
      // The pre-3.2 key kept only [a-z0-9] and erased these entirely.
      expect(
        LibraryMatcher.findInLibrary(
          _library,
          title: 'أنت عمري',
          artist: 'أم كلثوم',
        )?.id,
        '2',
      );
      expect(
        LibraryMatcher.findInLibrary(
          _library,
          title: 'أغنية أخرى',
          artist: 'أم كلثوم',
        ),
        isNull,
      );
    });

    test('a multi-artist playlist entry tries the primary artist', () {
      expect(
        LibraryMatcher.findInLibrary(
          _library,
          title: 'Enta Omri',
          artist: 'Umm Kulthum, Orchestra',
        )?.id,
        '1',
      );
    });

    test('bare title matches only when unique', () {
      expect(
        LibraryMatcher.findInLibrary(
          _library,
          title: 'Enta Omri',
          artist: '',
        )?.id,
        '1',
      );
      expect(
        LibraryMatcher.findInLibrary(_library, title: 'Home', artist: ''),
        isNull,
      );
    });
  });

  group('matchPlaylistEntries', () {
    test('every entry is accounted for once', () {
      final result = matchPlaylistEntries(const [
        PlaylistMatchEntry(title: 'Enta Omri', artist: 'Umm Kulthum'),
        PlaylistMatchEntry(title: 'Enta Omri', artist: 'Umm Kulthum'),
        PlaylistMatchEntry(title: 'Not Owned', artist: 'Someone'),
        PlaylistMatchEntry(title: '  '),
        PlaylistMatchEntry(title: 'أنت عمري', artist: 'أم كلثوم'),
      ], _library);
      expect(result.matched.map((t) => t.id), ['1', '2']);
      expect(result.missing.single.title, 'Not Owned');
      expect(result.duplicates, 1);
      expect(result.skipped, 1);
    });
  });

  group('files', () {
    test('M3U with EXTINF', () {
      final doc = parsePlaylistFile(
        '#EXTM3U\n#PLAYLIST:Evening\n#EXTINF:200,Umm Kulthum - Enta Omri\n'
            '/old/path.mp3\n#EXTINF:180,M83 - Midnight City\nx.mp3\n',
        'evening.m3u',
      );
      expect(doc.name, 'Evening');
      expect(doc.entries, hasLength(2));
      expect(matchPlaylistEntries(doc.entries, _library).matched, hasLength(2));
    });

    test('CSV with headings, quotes and embedded commas', () {
      final doc = parsePlaylistFile(
        'Track Name,Artist Name(s),Album\n'
            '"Enta Omri","Umm Kulthum","Live, Cairo"\n'
            'Missing Song,Someone,\n',
        'export.csv',
      );
      expect(doc.entries.first.title, 'Enta Omri');
      expect(doc.entries.first.artist, 'Umm Kulthum');
      expect(doc.entries, hasLength(2));
    });

    test('CSV without a title heading refuses clearly', () {
      expect(
        () => parsePlaylistFile('a,b\n1,2\n', 'x.csv'),
        throwsA(
          isA<PlaylistMatchException>().having(
            (e) => e.message,
            'message',
            contains('heading'),
          ),
        ),
      );
    });

    test('generic JSON list and nested track objects', () {
      final list = parsePlaylistFile(
        jsonEncode([
          {'title': 'Enta Omri', 'artist': 'Umm Kulthum'},
          {
            'track': {
              'name': 'Midnight City',
              'artists': [
                {'name': 'M83'},
              ],
            },
          },
        ]),
        'list.json',
      );
      expect(
        matchPlaylistEntries(list.entries, _library).matched,
        hasLength(2),
      );

      final object = parsePlaylistFile(
        jsonEncode({
          'name': 'Tonight',
          'tracks': [
            {'title': 'Enta Omri', 'artist': 'Umm Kulthum', 'sha256': 'aaa'},
          ],
        }),
        'tonight.json',
      );
      expect(object.name, 'Tonight');
      expect(object.entries.single.sha256, 'aaa');
    });

    test('unknown file refuses by name', () {
      expect(
        () => parsePlaylistFile('hello', 'notes.docx'),
        throwsA(isA<PlaylistMatchException>()),
      );
    });
  });

  group('pasted track list', () {
    test('numbers, dashes and bare titles', () {
      final entries = parseTracklistText(
        '1. Umm Kulthum - Enta Omri\n02) M83 — Midnight City\n\nHome\n',
      );
      expect(entries, hasLength(3));
      expect(entries[0].artist, 'Umm Kulthum');
      expect(entries[1].title, 'Midnight City');
      expect(entries[2].artist, isEmpty);
    });
  });

  group('Spotify public playlist metadata', () {
    test('only open.spotify.com playlist links are accepted', () {
      expect(
        spotifyPlaylistIdFromUrl(
          'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=x',
        ),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(
        spotifyPlaylistIdFromUrl(
          'https://open.spotify.com/intl-fr/playlist/37i9dQZF1DXcBWIGoYBM5M',
        ),
        '37i9dQZF1DXcBWIGoYBM5M',
      );
      expect(
        spotifyPlaylistIdFromUrl('https://open.spotify.com/track/abc1234567'),
        isNull,
      );
      expect(
        spotifyPlaylistIdFromUrl('https://evil.example/playlist/abc1234567'),
        isNull,
      );
      expect(
        spotifyPlaylistIdFromUrl('http://open.spotify.com/playlist/abc1234567'),
        isNull,
      );
      expect(
        spotifyPlaylistIdFromUrl('https://127.0.0.1/playlist/abc1234567'),
        isNull,
      );
    });

    test('embed page JSON yields titles and artists only', () {
      final data = jsonEncode({
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'entity': {
                  'name': 'Evening in Cairo',
                  'trackList': [
                    {'title': 'Enta Omri', 'subtitle': 'Umm Kulthum'},
                    {'title': 'Not Owned', 'subtitle': 'Someone'},
                  ],
                },
              },
            },
          },
        },
      });
      final doc = parseSpotifyEmbedHtml(
        '<html><script id="__NEXT_DATA__" type="application/json">$data</script></html>',
      );
      expect(doc.name, 'Evening in Cairo');
      expect(doc.entries, hasLength(2));
      expect(doc.note, contains('titles and artists only'));
      final result = matchPlaylistEntries(doc.entries, _library);
      expect(result.matched.single.id, '1');
      expect(result.missing.single.title, 'Not Owned');
    });

    test('a changed or private page fails with a clear sentence', () {
      expect(
        () => parseSpotifyEmbedHtml('<html>no data here</html>'),
        throwsA(
          isA<PlaylistMatchException>().having(
            (e) => e.message,
            'message',
            contains('private'),
          ),
        ),
      );
    });
  });

  group('my own video routing', () {
    test('video to Videos, audio to Library, rest refused', () {
      expect(
        ownVideoDestination('concert.mp4', VideoPlatform.android),
        OwnVideoDestination.videos,
      );
      expect(
        ownVideoDestination('concert.mkv', VideoPlatform.android),
        OwnVideoDestination.videos,
      );
      expect(
        ownVideoDestination('concert.mkv', VideoPlatform.ios),
        OwnVideoDestination.unsupported,
      );
      expect(
        ownVideoDestination('song.m4a', VideoPlatform.android),
        OwnVideoDestination.library,
      );
      expect(
        ownVideoDestination('notes.pdf', VideoPlatform.android),
        OwnVideoDestination.unsupported,
      );
    });
  });
}
