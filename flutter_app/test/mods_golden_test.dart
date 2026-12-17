// Phase 6 mods goldens -> ../../screenshots/
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/mods/mod_package.dart';
import 'package:btmu/features/mods/mod_store.dart';
import 'package:btmu/features/mods/mods_screen.dart';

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
                  child: LivingSea(
                      page: SeaPage.settings, forceFallback: true)),
              Padding(padding: const EdgeInsets.only(top: 40), child: screen),
            ]),
          ),
        ),
      ),
    );

void main() {
  testWidgets('mods import settings golden', (tester) async {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = await tester.runAsync(() => Directory.systemTemp.createTemp('btmus_mods_golden_'));
    addTearDown(() => tmp!.delete(recursive: true));
    final store = ModStore(Directory('${tmp!.path}/mods'));
    final manifest = {
      'btmusMod': 1, 'id': 'com.example.deepsea', 'name': 'Deep Sea',
      'author': 'Example', 'version': '1.0.0',
      'description': 'Deeper blue sea, new screen.',
      'layer': 'A', 'btmus': {'min': '4.0.0', 'max': null},
      'permissions': ['ui.theme', 'ui.screens'], 'hosts': <String>[],
      'modules': [
        {'type': 'theme', 'file': 'theme.json'},
        {'type': 'screen', 'file': 'screen.json'},
      ],
      'scripts': <Object?>[],
    };
    final archive = Archive()
      ..addFile(ArchiveFile('manifest.json', 0,
          utf8.encode(jsonEncode(manifest))))
      ..addFile(ArchiveFile('theme.json', 0,
          utf8.encode('{"pages":{"home":{"dominant":"#2A7CA5"}}}')))
      ..addFile(ArchiveFile('screen.json', 0,
          utf8.encode('{"id":"deepsea","title":"Deep Sea","blocks":[]}')));
    for (final f in archive) {
      f.size = (f.content as List<int>).length;
    }
    await tester.runAsync(() => store.install(ModPackage.validateZip(
        ZipEncoder().encode(archive)!, source: 'deepsea.zip')));
    await tester.runAsync(() async {
      await tester.pumpWidget(_wrap(ModsScreen(storeOverride: store)));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    await expectLater(find.byType(ModsScreen),
        matchesGoldenFile('../../screenshots/btmus-4.0-import-settings.png'));
  });
}
