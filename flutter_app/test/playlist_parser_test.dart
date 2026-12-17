import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';

void main() {
  group('isPlaylistContent (content, not extension)', () {
    test('detects catalog, EXTINF-only and HLS tags', () {
      expect(
          M3uParser.isPlaylistContent('#EXTM3U\n#EXTINF:-1,A\nx.mp3'), isTrue);
      expect(M3uParser.isPlaylistContent('#EXTINF:-1,A\nx.mp3'), isTrue);
      expect(
        M3uParser.isPlaylistContent(
          '#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nseg.ts',
        ),
        isTrue,
      );
      // BOM + blank lines before the header still count.
      expect(M3uParser.isPlaylistContent('\uFEFF\n\n#EXTM3U\n'), isTrue);
    });

    test('rejects HTML, plain URL lists and late markers', () {
      expect(M3uParser.isPlaylistContent('<!DOCTYPE html><html>'), isFalse);
      expect(
        M3uParser.isPlaylistContent(
          'https://example.com/a.mp3\nhttps://example.com/b.mp3',
        ),
        isFalse,
      );
      final late = '${List.filled(25, '# comment').join('\n')}\n#EXTM3U';
      expect(M3uParser.isPlaylistContent(late), isFalse);
      expect(M3uParser.isPlaylistContent(''), isFalse);
    });
  });

  group('catalog', () {
    const content = '''
#EXTM3U x-tvg-url="https://example.com/epg.xml"
#EXTINF:-1 tvg-id="ch1" tvg-logo="logos/ch1.png" group-title="News, World",Channel One, HD
https://cdn.example.com/live/ch1.m3u8
#EXTINF:213 tvg-id="song1" group-title="Music",Song One
tracks/song-one.mp3
#EXTGRP:Movies
#EXTINF:-1,Movie Night
https://cdn.example.com/movie.mp4?token=abc
https://cdn.example.com/bare%20track.flac
#EXTINF:-1 tvg-name="Named Only" group-title="Music",
https://cdn.example.com/other.m3u
''';
    final base = Uri.parse('https://example.com/playlists/list.txt');
    final parsed = M3uParser.parse(content, baseUrl: base);

    test('kind, count, groups, not live, no variants/segments', () {
      expect(parsed.kind, PlaylistKind.catalog);
      expect(parsed.entries, hasLength(5));
      expect(parsed.variants, isEmpty);
      expect(parsed.segments, isEmpty);
      expect(parsed.isLive, isFalse);
      expect(parsed.hasEndList, isFalse);
      expect(parsed.groups, ['News, World', 'Music', 'Movies']);
      expect(parsed.baseUrl, base);
    });

    test('EXTINF attrs: quoted commas, title comma, -1 duration', () {
      final ch = parsed.entries[0];
      expect(ch.title, 'Channel One, HD');
      expect(ch.group, 'News, World');
      expect(ch.tvgId, 'ch1');
      expect(ch.durationSeconds, isNull);
      expect(ch.kind, PlaylistEntryKind.hlsStream);
      expect(ch.isVideo, isTrue);
      // Relative logo resolved against the playlist URL.
      expect(
        ch.logoUrl.toString(),
        'https://example.com/playlists/logos/ch1.png',
      );
    });

    test('relative entry resolved, duration kept', () {
      final song = parsed.entries[1];
      expect(song.title, 'Song One');
      expect(song.durationSeconds, 213);
      expect(song.kind, PlaylistEntryKind.audioFile);
      expect(song.isVideo, isFalse);
      expect(
        song.url.toString(),
        'https://example.com/playlists/tracks/song-one.mp3',
      );
    });

    test('EXTGRP supplies group; query does not hide extension', () {
      final movie = parsed.entries[2];
      expect(movie.group, 'Movies');
      expect(movie.kind, PlaylistEntryKind.videoFile);
      expect(movie.isVideo, isTrue);
    });

    test('bare URL entry gets a title from the file name', () {
      final bare = parsed.entries[3];
      expect(bare.title, 'bare track');
      expect(bare.kind, PlaylistEntryKind.audioFile);
      expect(bare.group, 'Movies'); // EXTGRP still in effect
    });

    test('tvg-name title fallback and nested playlist kind', () {
      final nested = parsed.entries[4];
      expect(nested.title, 'Named Only');
      expect(nested.kind, PlaylistEntryKind.nestedPlaylist);
      expect(nested.isVideo, isFalse);
    });
  });

  group('HLS master', () {
    const content = '''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401f,mp4a.40.2"
low/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720,CODECS="avc1.640028,mp4a.40.2"
https://cdn.example.com/hi/index.m3u8
#EXT-X-STREAM-INF:RESOLUTION=320x180
tiny/index.m3u8
''';
    final parsed = M3uParser.parse(
      content,
      baseUrl: Uri.parse('https://example.com/master.m3u8'),
    );

    test('one stream, variants only, entries empty, live (no ENDLIST)', () {
      expect(parsed.kind, PlaylistKind.hlsMaster);
      expect(parsed.entries, isEmpty);
      expect(parsed.segments, isEmpty);
      expect(parsed.variants, hasLength(3));
      expect(parsed.isLive, isTrue);
      expect(parsed.hasEndList, isFalse);
    });

    test('variant attrs incl. quoted CODECS comma; bestVariant', () {
      final low = parsed.variants[0];
      expect(low.bandwidth, 800000);
      expect(low.resolution, '640x360');
      expect(low.codecs, 'avc1.4d401f,mp4a.40.2');
      expect(low.url.toString(), 'https://example.com/low/index.m3u8');
      expect(parsed.bestVariant?.bandwidth, 2500000);
      expect(parsed.variants[2].bandwidth, isNull);
    });
  });

  group('HLS media', () {
    test('VOD: segments, sequence, ENDLIST, AES-128 key, map', () {
      const content = '''
#EXTM3U
#EXT-X-VERSION:6
#EXT-X-TARGETDURATION:6
#EXT-X-MEDIA-SEQUENCE:42
#EXT-X-MAP:URI="init.mp4"
#EXT-X-KEY:METHOD=AES-128,URI="keys/key.bin",IV=0x0123456789ABCDEF0123456789ABCDEF
#EXTINF:6.006,
seg42.ts
#EXTINF:5.5,
seg43.ts
#EXT-X-ENDLIST
''';
      final parsed = M3uParser.parse(
        content,
        baseUrl: Uri.parse('https://cdn.example.com/vod/index.m3u8'),
      );
      expect(parsed.kind, PlaylistKind.hlsMedia);
      expect(parsed.entries, isEmpty);
      expect(parsed.variants, isEmpty);
      expect(parsed.isLive, isFalse);
      expect(parsed.hasEndList, isTrue);
      expect(parsed.targetDuration, 6);
      expect(parsed.mediaSequence, 42);
      expect(parsed.segments, hasLength(2));
      expect(parsed.segments[0].sequence, 42);
      expect(parsed.segments[1].sequence, 43);
      expect(parsed.segments[0].durationSeconds, closeTo(6.006, 0.001));
      expect(
        parsed.segments[0].url.toString(),
        'https://cdn.example.com/vod/seg42.ts',
      );
      expect(parsed.keyMethod, 'AES-128');
      expect(
        parsed.keyUri.toString(),
        'https://cdn.example.com/vod/keys/key.bin',
      );
      expect(parsed.keyIvHex, '0123456789abcdef0123456789abcdef');
      expect(parsed.isDrmProtected, isFalse);
      expect(
        parsed.mapUri.toString(),
        'https://cdn.example.com/vod/init.mp4',
      );
    });

    test('live: no ENDLIST means isLive', () {
      const content = '''
#EXTM3U
#EXT-X-TARGETDURATION:4
#EXT-X-MEDIA-SEQUENCE:100
#EXTINF:4.0,
live100.ts
#EXTINF:4.0,
live101.ts
''';
      final parsed = M3uParser.parse(content);
      expect(parsed.kind, PlaylistKind.hlsMedia);
      expect(parsed.isLive, isTrue);
      expect(parsed.hasEndList, isFalse);
      expect(parsed.segments.map((s) => s.sequence), [100, 101]);
      // No base URL: segment URLs stay relative.
      expect(parsed.segments.first.url.toString(), 'live100.ts');
    });

    test('DRM: SAMPLE-AES protected, NONE not', () {
      final drm = M3uParser.parse('''
#EXTM3U
#EXT-X-TARGETDURATION:6
#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://key"
#EXTINF:6,
seg.ts
#EXT-X-ENDLIST
''');
      expect(drm.keyMethod, 'SAMPLE-AES');
      expect(drm.isDrmProtected, isTrue);

      final clear = M3uParser.parse('''
#EXTM3U
#EXT-X-TARGETDURATION:6
#EXT-X-KEY:METHOD=NONE
#EXTINF:6,
seg.ts
#EXT-X-ENDLIST
''');
      expect(clear.isDrmProtected, isFalse);
    });
  });

  group('classifyUrl', () {
    test('audio / video / hls / nested / unknown, case + query', () {
      final cases = <String, PlaylistEntryKind>{
        'https://e.com/a.mp3': PlaylistEntryKind.audioFile,
        'https://e.com/a.m4a?x=1': PlaylistEntryKind.audioFile,
        'https://e.com/a.flac': PlaylistEntryKind.audioFile,
        'https://e.com/a.opus': PlaylistEntryKind.audioFile,
        'https://e.com/a.MP4': PlaylistEntryKind.videoFile,
        'https://e.com/a.mkv': PlaylistEntryKind.videoFile,
        'https://e.com/a.webm': PlaylistEntryKind.videoFile,
        'https://e.com/a.ts': PlaylistEntryKind.videoFile,
        'https://e.com/live.m3u8?token=z': PlaylistEntryKind.hlsStream,
        'https://e.com/list.m3u': PlaylistEntryKind.nestedPlaylist,
        'https://e.com/page.html': PlaylistEntryKind.unknown,
        'https://e.com/stream': PlaylistEntryKind.unknown,
        'https://e.com/': PlaylistEntryKind.unknown,
      };
      cases.forEach((url, kind) {
        expect(M3uParser.classifyUrl(Uri.parse(url)), kind, reason: url);
      });
    });
  });

  group('limits and unknown content', () {
    test('unknown content parses to unknown, empty', () {
      final parsed = M3uParser.parse('<html>not a playlist</html>');
      expect(parsed.kind, PlaylistKind.unknown);
      expect(parsed.entries, isEmpty);
      expect(parsed.isLive, isFalse);
      expect(parsed.bestVariant, isNull);
      expect(parsed.groups, isEmpty);
    });

    test('maxEntries enforced for catalog and segments', () {
      final catalog = StringBuffer('#EXTM3U\n');
      for (var i = 0; i < 5; i++) {
        catalog.writeln('#EXTINF:-1,Ch $i\nhttps://e.com/$i.mp3');
      }
      expect(
        () => M3uParser.parse(catalog.toString(), maxEntries: 3),
        throwsFormatException,
      );
      expect(
        M3uParser.parse(catalog.toString(), maxEntries: 5).entries,
        hasLength(5),
      );

      final media = StringBuffer(
        '#EXTM3U\n#EXT-X-TARGETDURATION:6\n',
      );
      for (var i = 0; i < 5; i++) {
        media.writeln('#EXTINF:6,\nseg$i.ts');
      }
      expect(
        () => M3uParser.parse(media.toString(), maxEntries: 3),
        throwsFormatException,
      );
    });

    test('absurd line length throws', () {
      final content = '#EXTM3U\n#EXTINF:-1,${'x' * 20000}\nhttps://e.com/a.mp3';
      expect(() => M3uParser.parse(content), throwsFormatException);
    });
  });
}
