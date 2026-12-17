// Phase 3 playlist browse/intake goldens -> ../../screenshots/
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';
import 'package:btmu/features/playlist_import/playlist_import_screen.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('btsansfont')
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Bold.ttf'));
  await loader.load();
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    for (final p in [
      '${dir.path}/material_fonts/MaterialIcons-Regular.otf',
      '${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf',
      '${dir.path}/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]) {
      final f = File(p);
      if (await f.exists()) {
        final bytes = await f.readAsBytes();
        await (FontLoader('MaterialIcons')
              ..addFont(Future.value(ByteData.view(bytes.buffer))))
            .load();
        return;
      }
    }
    dir = dir.parent;
  }
}

Widget _wrap(Widget screen) => ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: BttTheme.buildDarkTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(390, 844), disableAnimations: true),
          child: Scaffold(
            body: Stack(children: [
              const ColoredBox(color: Color(0xFF0A0A09)),
              const Positioned.fill(
                  child: LivingSea(page: SeaPage.importPage, forceFallback: true)),
              Padding(padding: const EdgeInsets.only(top: 40), child: screen),
            ]),
          ),
        ),
      ),
    );

void main() {
  setUpAll(_loadFonts);

  testWidgets('playlist intake golden', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(const PlaylistImportScreen()));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../screenshots/btmus-4.0-playlist-import.png'),
    );
  });

  testWidgets('playlist browse golden + search filters', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final playlist = M3uParser.parse(
      '#EXTM3U\n'
      '#EXTINF:-1 group-title="Sea Songs",Midnight Sea\n'
      'https://example.com/midnight.mp3\n'
      '#EXTINF:-1 group-title="Channels",Harbour TV\n'
      'https://example.com/harbour.m3u8\n'
      '#EXTINF:-1 group-title="Sea Songs",Terracotta Sky\n'
      'https://example.com/sky.mp4\n',
      baseUrl: Uri.parse('https://example.com/list.m3u'),
    );
    await tester.pumpWidget(_wrap(PlaylistBrowseScreen(
      playlist: playlist,
      sourceLabel: 'example.com',
    )));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Midnight Sea'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../../screenshots/btmus-4.0-playlist-browse.png'),
    );
    await tester.enterText(find.byType(TextField), 'harbour');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Harbour TV'), findsOneWidget);
    expect(find.text('Midnight Sea'), findsNothing);
  });
}
