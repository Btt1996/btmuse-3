// First-use name (Ahmed 2026-12-25): ask once, save, greet by it,
// editable in Settings. Goldens: first-use + home-named.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/shell/opening_lockup.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/user_name.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/storage/secure_credentials_store.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/home/home_screen.dart';

Track _t(String id, String title, String artist) => Track(
      id: id, title: title, artist: artist, album: 'Sea Album',
      durationSeconds: 238, localFilePath: '/tmp/$id.mp3', format: 'mp3',
      fileSizeBytes: 5000000, sha256: id.padRight(64, '0'),
      sourceProvider: 'local_file', addedAtMs: 1);

Future<void> _fonts() async {
  final inter = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-Medium.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-Bold.ttf'));
  await inter.load();
  final serif = FontLoader('InstrumentSerif')
    ..addFont(rootBundle.load('assets/fonts/InstrumentSerif-Regular.ttf'));
  await serif.load();
  final root = Platform.environment['FLUTTER_ROOT'];
  final candidates = <String>[
    if (root != null) '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ];
  var dir = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    candidates.add('${dir.path}/material_fonts/MaterialIcons-Regular.otf');
    candidates.add('${dir.path}/artifacts/material_fonts/MaterialIcons-Regular.otf');
    candidates.add('${dir.path}/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    dir = dir.parent;
  }
  for (final path in candidates) {
    final f = File(path);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      final loader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
      return;
    }
  }
}

Widget _app({required bool home}) {
  final tracks = [_t('1', 'Midnight Sea', 'Nour'), _t('2', 'Terracotta Sky', 'Desert Lines')];
  return ProviderScope(
    overrides: [
      libraryTracksProvider.overrideWith((ref) async => tracks),
      playlistsProvider.overrideWith((ref) async => <Playlist>[]),
      audioHandlerProvider.overrideWith((ref) => BttAudioHandler(
          LibraryRepository(LocalDatabase.instance), SecureCredentialsStore())),
    ],
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BttTheme.buildDarkTheme(),
      home: MediaQuery(
        data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 47),
            disableAnimations: true),
        child: Scaffold(
          body: Stack(children: [
            const ColoredBox(color: Color(0xFF0A0A09)),
            const Positioned.fill(
                child: LivingSea(page: SeaPage.home, forceFallback: true)),
            if (home)
              const Padding(
                  padding: EdgeInsets.only(top: 88), child: HomeScreen()),
            const OpeningLockup(),
            const FirstUseNameOverlay(),
          ]),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(_fonts);

  test('name saves, trims, reloads', () async {
    SharedPreferences.setMockInitialValues({});
    final n = UserNameNotifier();
    await n.load();
    expect(n.state.needsOnboarding, isTrue);
    await n.save('  Sara   Ben  ');
    expect(n.state.name, 'Sara Ben');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(UserNameNotifier.key), 'Sara Ben');
    final n2 = UserNameNotifier();
    await n2.load();
    expect(n2.state.name, 'Sara Ben');
    expect(n2.state.needsOnboarding, isFalse);
  });

  testWidgets('golden first-use asks name, save dismisses', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(home: true));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Hello,'), findsOneWidget);
    expect(find.text("what's your name?"), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-first-use-name.png'));
    await tester.enterText(
        find.byKey(const ValueKey('first-use-name-field')), 'Sara');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('first-use-name-save')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('first-use-name-card')), findsNothing);
    expect(find.textContaining('Sara.'), findsOneWidget);
  });

  testWidgets('golden home greets saved name, logo inset', (tester) async {
    SharedPreferences.setMockInitialValues({UserNameNotifier.key: 'Sara'});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(home: true));
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.textContaining('Sara.'), findsOneWidget);
    expect(find.byKey(const ValueKey('first-use-name-card')), findsNothing);
    // Logo: tiny space from edge — 14px, not extremely left (was 2).
    final logo = find.byKey(const ValueKey('bt-lockup-corner'));
    expect(tester.getTopLeft(logo).dx, 14);
    expect(tester.getTopLeft(logo).dy, 53); // safe top 47 + 6, under time
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-home-named.png'));
  });
}
