// Btmus 4.0 design-v2 goldens / screenshots.
//
// Run:  flutter test test/golden_4_0_test.dart --update-goldens
// Writes ../../screenshots/btmus-4.0-<name>.png (i.e.
// btmus-4.0/screenshots/) for home, library, import, connect,
// settings, folded, player-playing and player-paused at 390x844.
//
// Fonts: btsansfont from the app assets, plus MaterialIcons loaded
// from the Flutter SDK's bundled material_fonts so icons render as
// real glyphs instead of tofu boxes. If the SDK font cannot be
// found the harness still runs (icons fall back), it never crashes.
//
// Player goldens seed a queue through a handler subclass that only
// overrides the read-side getters/streams the player consumes
// (currentTrack/currentTracks/streams + playbackState/mediaItem
// subjects). No player files are touched and no audio is played.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/shell/opening_lockup.dart';
import 'package:btmu/app/sharbon/sharbon_engine.dart';
import 'package:btmu/app/sharbon/sharbon_overlay.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/folding_nav_bar.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/core/storage/secure_credentials_store.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/addons/addons_screen.dart';
import 'package:btmu/features/connect/connect_screen.dart';
import 'package:btmu/features/home/home_screen.dart';
import 'package:btmu/features/import_center/import_center_screen.dart';
import 'package:btmu/features/library/library_screen.dart';
import 'package:btmu/features/player/full_screen_player.dart';
import 'package:btmu/features/settings/settings_screen.dart';

Track _t(String id, String title, String artist) => Track(
      id: id,
      title: title,
      artist: artist,
      album: 'Sea Album',
      durationSeconds: 238,
      localFilePath: '/tmp/$id.mp3',
      format: 'mp3',
      fileSizeBytes: 5000000,
      sha256: id.padRight(64, '0'),
      sourceProvider: 'local_file',
      addedAtMs: 1,
    );

final _tracks = [
  _t('1', 'Midnight Sea', 'Ahmed'),
  _t('2', 'Terracotta Sky', 'Desert Lines'),
  _t('3', 'Night Harbour', 'Slow Currents'),
  _t('4', 'Ivory Rain', 'Paper Moons'),
];

/// Read-side seeded handler for the player goldens: a real queue of
/// [_tracks] with track 2 current, playing or paused at 1:47 / 3:58.
/// Playback itself is never started.
class _SeededHandler extends BttAudioHandler {
  _SeededHandler({required bool playing})
      : super(LibraryRepository(LocalDatabase.instance),
            SecureCredentialsStore()) {
    playbackState.add(PlaybackState(
      controls: const [],
      processingState: AudioProcessingState.ready,
      playing: playing,
      updatePosition: const Duration(seconds: 107),
      bufferedPosition: const Duration(seconds: 238),
      speed: 1,
      queueIndex: 1,
    ));
    mediaItem.add(const MediaItem(
      id: '2',
      title: 'Terracotta Sky',
      artist: 'Desert Lines',
      album: 'Sea Album',
      duration: Duration(seconds: 238),
    ));
  }

  @override
  Track? get currentTrack => _tracks[1];

  @override
  List<Track> get currentTracks => List.unmodifiable(_tracks);

  @override
  Stream<Track?> get currentTrackStream =>
      Stream<Track?>.value(_tracks[1]).asBroadcastStream();

  @override
  Stream<List<Track>> get queueStream =>
      Stream<List<Track>>.value(_tracks).asBroadcastStream();
}

Future<void> _loadFonts() async {
  final loader = FontLoader('Inter')
    ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-Medium.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-SemiBold.ttf'))
    ..addFont(rootBundle.load('assets/fonts/Inter-Bold.ttf'));
  await loader.load();
  final serif = FontLoader('InstrumentSerif')
    ..addFont(rootBundle.load('assets/fonts/InstrumentSerif-Regular.ttf'));
  await serif.load();
  await _loadMaterialIcons();
}

/// MaterialIcons is not an app asset; in tests the icon font is not
/// loaded by default and every Icon renders as a tofu box. Load the
/// SDK's bundled copy: $FLUTTER_ROOT/bin/cache/artifacts/
/// material_fonts/MaterialIcons-Regular.otf, deriving FLUTTER_ROOT
/// from the flutter_tester executable path when the env var is unset.
Future<void> _loadMaterialIcons() async {
  final candidates = <String>[];
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root != null && root.isNotEmpty) {
    candidates.add(
        '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  }
  // .../bin/cache/artifacts/engine/<platform>/flutter_tester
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
  // Not found: goldens still generate, icons as fallback boxes.
  // ignore: avoid_print
  print('golden harness: MaterialIcons-Regular.otf not found; '
      'icons will render as fallback boxes');
}

const _destinations = <FoldingNavDestination>[
  FoldingNavDestination(
      tabIndex: 0,
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home'),
  FoldingNavDestination(
      tabIndex: 1,
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
      label: 'Library'),
  FoldingNavDestination(
      tabIndex: 2,
      icon: Icons.download_rounded,
      selectedIcon: Icons.download_rounded,
      label: 'Import'),
  FoldingNavDestination(
      tabIndex: 3,
      icon: Icons.wb_sunny_outlined,
      selectedIcon: Icons.wb_sunny_rounded,
      label: 'Settings'),
];

void _noop() {}
void _noopInt(int _) {}

Widget _shell(
  SeaPage page,
  Widget screen, {
  bool folded = false,
  bool playing = false,
  bool showBar = true,
  int selectedTab = 0,
  BttAudioHandler? handler,
}) {
  final engine = SharbonEngine();
  return ProviderScope(
    overrides: [
      libraryTracksProvider.overrideWith((ref) async => _tracks),
      playlistsProvider.overrideWith((ref) async => <Playlist>[]),
      storageStatsProvider.overrideWith((ref) async =>
          const LibraryStorageStats(
              trackCount: 4,
              totalBytes: 20000000,
              duplicateGroupsCount: 0,
              bytesBySource: {},
              trackCountBySource: {},
              missingFilesCount: 0)),
      audioHandlerProvider.overrideWith((ref) =>
          handler ??
          BttAudioHandler(
            LibraryRepository(LocalDatabase.instance),
            SecureCredentialsStore(),
          )),
    ],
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
            Padding(
                padding: const EdgeInsets.only(top: 78),
                child: screen), // matches app shell lockup clearance
            Positioned.fill(
              child: SharbonOverlay(
                engine: engine,
                playing: playing,
                hasTrack: playing,
                folded: folded,
                progress: 0.45,
                size: 62,
                homePoint: const SharbonPoint(0.86, 0.68),
              ),
            ),
            const OpeningLockup(),
            if (showBar)
              Positioned(
                left: 22,
                right: 22,
                bottom: 26,
                child: FoldingNavBar(
                  expansion: folded ? 0 : 1,
                  selectedIndex: selectedTab,
                  destinations: _destinations,
                  onSelected: _noopInt,
                  onExpandTap: _noop,
                  onPlayTap: _noop,
                  isPlaying: playing,
                  playbackProgress: folded ? 0.45 : null,
                ),
              ),
          ]),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await _loadFonts();
  });
  final cases = <String, Widget Function()>{
    'home': () => _shell(SeaPage.home, const HomeScreen()),
    'library': () =>
        _shell(SeaPage.library, const LibraryScreen(), selectedTab: 1),
    'import': () =>
        _shell(SeaPage.importPage, const ImportCenterScreen(), selectedTab: 2),
    'connect': () => _shell(SeaPage.connect, const ConnectScreen()),
    'settings': () =>
        _shell(SeaPage.settings, const SettingsScreen(), selectedTab: 3),
    'folded': () => _shell(SeaPage.library, const LibraryScreen(),
        folded: true, playing: true, selectedTab: 1),
    'player-playing': () => _shell(
          SeaPage.player,
          const FullScreenPlayer(),
          playing: true,
          showBar: false,
          handler: _SeededHandler(playing: true),
        ),
    'addons': () => _shell(SeaPage.connect, const AddonsScreen()),
    'player-closed': () => _shell(
          SeaPage.player,
          const FullScreenPlayer(),
          playing: true,
          showBar: false,
          handler: _SeededHandler(playing: true),
        ),
    'player-paused': () => _shell(
          SeaPage.player,
          const FullScreenPlayer(),
          showBar: false,
          handler: _SeededHandler(playing: false),
        ),
  };
  for (final e in cases.entries) {
    testWidgets('golden 4.0 ${e.key}', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(e.value());
      await tester.pump(const Duration(milliseconds: 500));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      // btmus-4.0/screenshots/ — two levels up from flutter_app/test/.
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('../../screenshots/btmus-4.0-${e.key}.png'));
    });
  }

  testWidgets('golden 4.0 player-open (one button -> panel)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_shell(
      SeaPage.player,
      const FullScreenPlayer(),
      playing: true,
      showBar: false,
      handler: _SeededHandler(playing: true),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Closed: one button, no four-option list.
    expect(find.byKey(const ValueKey('player-options-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-options-panel')), findsNothing);
    expect(find.text('Equaliser'), findsNothing);
    // Ahmed: Lyrics pill where Scan data was; Scan data only in panel.
    expect(find.byKey(const ValueKey('player-lyrics-button')), findsOneWidget);
    expect(find.text('Scan data of song'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('player-options-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // Open: panel with all four functions.
    expect(find.byKey(const ValueKey('player-options-panel')), findsOneWidget);
    for (final label in ['Queue', 'Lyrics', 'Equaliser', 'Volume', 'Scan data of song']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-player-open.png'));
  });

  testWidgets('golden 4.0 settings-bottom (Change icon last)', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        _shell(SeaPage.settings, const SettingsScreen(), selectedTab: 3));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Ahmed 2026-12-25: Change icon is the last Settings option —
    // scroll to the very bottom and prove nothing follows it.
    await tester.scrollUntilVisible(find.text('Change icon'), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -250));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Change icon'), findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-settings-bottom.png'));
  });

  testWidgets('golden 4.0 player-volume-line (left/right + gate)',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_shell(
      SeaPage.player,
      const FullScreenPlayer(),
      playing: true,
      showBar: false,
      handler: _SeededHandler(playing: true),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    // Ahmed: Volume very left, Lyrics right, same line.
    final volumeBtn = find.byKey(const ValueKey('player-volume-button'));
    final lyricsBtn = find.byKey(const ValueKey('player-lyrics-button'));
    expect(volumeBtn, findsOneWidget);
    expect(lyricsBtn, findsOneWidget);
    expect(tester.getTopLeft(volumeBtn).dx,
        lessThan(tester.getTopLeft(lyricsBtn).dx));
    expect(
        (tester.getCenter(volumeBtn).dy - tester.getCenter(lyricsBtn).dy)
            .abs(),
        lessThan(2));
    expect(find.byKey(const ValueKey('player-volume-line')), findsNothing);
    await tester.tap(volumeBtn);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('player-volume-line')), findsOneWidget);
    // Gate: locked by default — trying to cross 100% stays at 100%.
    final slider = tester.widget<Slider>(
        find.byKey(const ValueKey('player-volume-slider')));
    expect(slider.max, 3.0);
    slider.onChanged!(2.5);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Volume 100%'), findsOneWidget);
    expect(find.textContaining('enable over 100% in Settings'),
        findsOneWidget);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('../../screenshots/btmus-4.0-player-volume-open.png'));
  });

  testWidgets('golden 4.0 settings boost-over-100 toggle', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
        _shell(SeaPage.settings, const SettingsScreen(), selectedTab: 3));
    await tester.pump(const Duration(milliseconds: 500));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-boost-over-100-toggle')), 300,
        scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 120));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Allow volume over 100%'), findsOneWidget);
    final toggle = tester.widget<Switch>(
        find.byKey(const ValueKey('settings-boost-over-100-toggle')));
    expect(toggle.value, isFalse);
    await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
            '../../screenshots/btmus-4.0-settings-boost-toggle.png'));
  });
}
