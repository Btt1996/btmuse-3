// Btmus 4.0 Phase 3 playlist players — goldens + live-seek rules.
//
// Run:  flutter test test/playlist_players_golden_test.dart
//         --update-goldens
// Writes ../../screenshots/btmus-4.0-remote-video.png and
// btmus-4.0-stream-audio.png (btmus-4.0/screenshots/) at 390x844,
// same harness as golden_4_0_test.dart: btsansfont from the app
// assets, MaterialIcons from the Flutter SDK so icons are real
// glyphs, btbg55 LivingSea fallback behind a transparent scaffold.
// No Sharbon overlay on these screens, by design.
//
// Both screens render in previewOnly: chrome over the liquid
// island, no controller, no player, no network.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/playlist_import/remote_video_player_screen.dart';
import 'package:btmu/features/playlist_import/stream_audio_player_screen.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('btsansfont')
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Bold.ttf'));
  await loader.load();
  await _loadMaterialIcons();
}

/// Same SDK-font hunt as golden_4_0_test.dart: without it every
/// Icon is a tofu box in tests.
Future<void> _loadMaterialIcons() async {
  final candidates = <String>[];
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && root.isNotEmpty) {
    candidates.add(
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  }
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    candidates.add('${dir.path}/material_fonts/MaterialIcons-Regular.otf');
    candidates
        .add('${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
    candidates.add(
        '${dir.path}/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    dir = dir.parent;
  }
  for (final path in candidates) {
    final file = File(path);
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
      return;
    }
  }
  // ignore: avoid_print
  print('playlist players golden: MaterialIcons-Regular.otf not '
      'found; icons will render as fallback boxes');
}

Widget _shell(SeaPage page, Widget screen) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BttTheme.buildDarkTheme(),
      home: MediaQuery(
        data:
            const MediaQueryData(size: Size(390, 844), disableAnimations: true),
        child: Scaffold(
          body: Stack(children: [
            const ColoredBox(color: Color(0xFF0A0A09)),
            Positioned.fill(child: LivingSea(page: page, forceFallback: true)),
            Padding(padding: const EdgeInsets.only(top: 40), child: screen),
          ]),
        ),
      ),
    ),
  );
}

Widget _liveVideo() => _shell(
      SeaPage.videos,
      RemoteVideoPlayerScreen(
        url: Uri.parse('https://example.com/night-harbour/live.m3u8'),
        title: 'Night Harbour Live',
        group: 'Sea Channels',
        isLive: true,
        previewOnly: true,
      ),
    );

Widget _streamAudio() => _shell(
      SeaPage.player,
      StreamAudioPlayerScreen(
        url: Uri.parse('https://example.com/terracotta-sky.mp3'),
        title: 'Terracotta Sky',
        group: 'Desert Lines',
        previewOnly: true,
      ),
    );

Future<void> _pumpGolden(WidgetTester tester, Widget widget) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(widget);
  await tester.pump(const Duration(milliseconds: 500));
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 500));
  }
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
  await tester.pump();
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('golden remote video (live)', (tester) async {
    await _pumpGolden(tester, _liveVideo());
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-remote-video.png'));
  });

  testWidgets('golden stream audio', (tester) async {
    await _pumpGolden(tester, _streamAudio());
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-stream-audio.png'));
  });

  testWidgets('live video preview: LIVE badge, no seek slider', (tester) async {
    await _pumpGolden(tester, _liveVideo());
    expect(find.text('LIVE'), findsWidgets);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Night Harbour Live'), findsOneWidget);
  });

  testWidgets('live audio preview: LIVE badge, no seek slider', (tester) async {
    await _pumpGolden(
      tester,
      _shell(
        SeaPage.player,
        StreamAudioPlayerScreen(
          url: Uri.parse('https://example.com/radio/live.mp3'),
          title: 'Harbour Radio',
          group: 'Sea Channels',
          isLive: true,
          previewOnly: true,
        ),
      ),
    );
    expect(find.text('LIVE'), findsWidgets);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('VOD previews keep their seek slider', (tester) async {
    await _pumpGolden(tester, _streamAudio());
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('1:47'), findsOneWidget);
    expect(find.text('3:58'), findsOneWidget);

    await _pumpGolden(
      tester,
      _shell(
        SeaPage.videos,
        RemoteVideoPlayerScreen(
          url: Uri.parse('https://example.com/film.mp4'),
          title: 'A Film From The Playlist',
          group: 'Sea Channels',
          previewOnly: true,
        ),
      ),
    );
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('LIVE'), findsNothing);
  });
}
