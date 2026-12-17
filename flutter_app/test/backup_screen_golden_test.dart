// Btmus 4.0 Phase 2 — backup screen (one .btmu file, all songs).
//
// Widget + golden coverage for the estimate state (song count, real
// size, missing-file warning, last-backup line) and the archive
// restore-preview state, with a fake BtmuArchiveService. No picker,
// no device, no real library.
//
// Regenerate the golden:
//   flutter test test/backup_screen_golden_test.dart --update-goldens
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/backup/backup_screen.dart';
import 'package:btmu/features/backup/btmu_archive_service.dart';

class _FakeArchiveService extends BtmuArchiveService {
  _FakeArchiveService()
      : super(
          library: LibraryRepository(LocalDatabase.instance),
          playlists: PlaylistRepository(LocalDatabase.instance),
          audioDirectory: Directory.systemTemp,
        );

  @override
  Future<BtmuBackupEstimate> estimate() async => const BtmuBackupEstimate(
        trackCount: 1284,
        totalBytes: 5368709120, // 5.00 GB
        missingFileCount: 3,
      );

  @override
  Future<BtmuArchiveRestoreReport> restore(
    File file, {
    bool confirm = false,
    BtmuBackupProgress? onProgress,
    BtmuCancelToken? cancelToken,
  }) async {
    onProgress?.call(1.0, 'Done');
    return const BtmuArchiveRestoreReport(
      addedTracks: 1200,
      alreadyInLibrary: 84,
      playlistsCreated: 12,
      playlistsSkipped: 1,
      restoredSettings: {},
    );
  }
}

BtmuArchivePreview _preview() => BtmuArchivePreview(
      createdAt: DateTime.utc(2026, 12, 17, 9, 30),
      appVersion: '4.0.0',
      trackCount: 1284,
      playlistCount: 13,
      totalBytes: 5368709120,
      newTrackCount: 1200,
      alreadyInLibraryCount: 84,
    );

Future<void> _loadFonts() async {
  final loader = FontLoader('btsansfont')
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Regular.ttf'))
    ..addFont(rootBundle.load('assets/fonts/btsansfont-Bold.ttf'));
  await loader.load();
  // MaterialIcons from the Flutter SDK, same approach as
  // golden_4_0_test.dart; absence only degrades icons to boxes.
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
      final icons = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await icons.load();
      return;
    }
  }
}

Widget _harness({bool withPreview = false}) {
  return ProviderScope(
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: BttTheme.buildDarkTheme(),
      home: MediaQuery(
        data:
            const MediaQueryData(size: Size(390, 844), disableAnimations: true),
        child: Scaffold(
          body: Stack(
            children: [
              const ColoredBox(color: Color(0xFF0A0A09)),
              const Positioned.fill(
                child: LivingSea(page: SeaPage.settings, forceFallback: true),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: BackupScreen(
                  archiveService: _FakeArchiveService(),
                  copy: const PlatformCopy(CopyPlatform.ios),
                  initialArchivePreview: withPreview ? _preview() : null,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    await _loadFonts();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'btmu_last_backup_at_ms':
          DateTime(2026, 12, 16, 21, 5).millisecondsSinceEpoch,
      'btmu_last_backup_bytes': 5368709120,
      'btmu_last_backup_song_count': 1284,
    });
  });

  test('formatBackupBytes uses real human units', () {
    expect(formatBackupBytes(0), '0 B');
    expect(formatBackupBytes(512), '512 B');
    expect(formatBackupBytes(1536), '1.5 KB');
    expect(formatBackupBytes(5 * 1024 * 1024), '5.0 MB');
    expect(formatBackupBytes(5368709120), '5.00 GB');
  });

  testWidgets(
      'estimate state: songs, real size, missing warning, '
      'last backup, iCloud save wording', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_harness());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('All your songs, one file'), findsOneWidget);
    expect(find.text('1,284'), findsOneWidget);
    expect(find.text('5.00 GB'), findsWidgets);
    expect(find.textContaining('no audio file on this phone'), findsOneWidget);
    expect(find.textContaining('Last backup 2026-12-16'), findsOneWidget);
    expect(find.text('Save to iCloud Drive'), findsOneWidget);
    expect(find.text('Restore from a .btmu file'), findsOneWidget);
    // The old metadata-only promise is gone.
    expect(find.textContaining('audio is NOT'), findsNothing);
    expect(find.textContaining('re-download'), findsNothing);
  });

  testWidgets('archive preview state restores through the fake',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_harness(withPreview: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(
      find.text('Every song in this file comes back'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Every song in this file comes back'), findsOneWidget);
    expect(find.textContaining('1,284 songs in backup'), findsOneWidget);
    expect(find.textContaining('1,200 new'), findsOneWidget);
    expect(find.textContaining('13 playlists in backup'), findsOneWidget);

    await tester.ensureVisible(find.text('Restore all songs'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Restore all songs'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.scrollUntilVisible(
      find.text('Your songs are back'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    expect(find.text('Your songs are back'), findsOneWidget);
    expect(
        find.textContaining('1200 songs restored with audio'), findsOneWidget);
  });

  testWidgets('golden backup screen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_harness());
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/btmus-4.0-backup.png'),
    );
  });
}
