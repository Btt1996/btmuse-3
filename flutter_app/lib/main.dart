import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/app.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/storage/secure_credentials_store.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/settings/custom_font_service.dart';
import 'package:btmu/features/mods/mod_runtime.dart';
import 'package:btmu/features/mods/mod_store.dart';
import 'package:btmu/features/provider/provider_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Ahmed crash audit 2026-12-25 (items 6/11, top priority): an
  // uncaught async error (a failed skip, a cover save racing a track
  // change) must never take the whole app down mid-song. Log it and
  // keep playing; the failing action reports through its own path.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('Btmus uncaught framework error: ${details.exception}');
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Btmus uncaught async error (kept alive): $error\n$stack');
    return true;
  };

  // Btmus 4.2: hard artwork cache cap. The default Flutter image cache
  // is allowed to grow to 100 MB / 1000 images, which on a 4 GB iPhone XS
  // Max translates to memory pressure during library scrolls. Lowered
  // further 2026-12-25 (crash after skipping 3-4 songs): 32 MB / 120
  // images. Covers decode at display size (btt_artwork.dart caps both
  // dimensions), so the visible set is a few MB; the rest is headroom
  // the OS never has to reclaim by killing other apps.
  PaintingBinding.instance.imageCache
    ..maximumSize = 120
    ..maximumSizeBytes = 32 * 1024 * 1024;

  // Item 16 + theme choice: load before the first frame so a
  // low-resources user never pays for one animated frame. Both
  // loaders self-guard; the try is belt and braces.
  // Plus Jakarta Sans (buttons) travels as base64 text in the repo
  // (binary cannot snapshot-push); load it via FontLoader, guarded.
  // Deferred after first frame (Ahmed 2026-12-25 touch death):
  // base64 font decode must never gate runApp/interactivity.
  unawaited(() async {
  try {
    final b64 =
        await rootBundle.loadString('ci/fonts/PlusJakartaSans.ttf.b64');
    final loader = FontLoader('PlusJakartaSans')
      ..addFont(Future.value(ByteData.sublistView(
          base64Decode(b64.replaceAll(RegExp(r'\s'), '')))));
    await loader.load();
    rootBundle.evict('ci/fonts/PlusJakartaSans.ttf.b64');
  } catch (e) {
    debugPrint('Btmus startup: Plus Jakarta load failed: $e');
  }
  }());

  try {
    await BtResourceMode.load();
    await BtThemeChoice.load();
  } catch (e) {
    debugPrint('Btmus startup: resource/theme load failed: $e');
  }

  final db = LocalDatabase.instance;
  // Guarded startup (Android white-screen fix): nothing before runApp()
  // may kill main(). A failure here is logged and the UI still starts;
  // repositories retry opening the database on first use.
  try {
    await db.database;
  } catch (e) {
    debugPrint('Btmus startup: database open failed, continuing: $e');
  }

  final store = SecureCredentialsStore();
  final libraryRepo = LibraryRepository(db);

  // v3.0.5, item 12: apply the saved theme before the first frame so
  // the app never flashes the default palette.
  var savedVariant = BttThemeVariant.signature;
  try {
    savedVariant = await store.getThemeVariant();
  } catch (e) {
    debugPrint('Btmus startup: theme load failed, using default: $e');
  }
  BttColors.applyVariant(savedVariant);

  // v3.0.5, item 9: load a user-imported font before the first frame.
  // A missing or unloadable file just means the built-in fonts are used.
  String? loadedFontFamily;
  try {
    final savedFontFile = await store.getCustomFontFileName();
    if (savedFontFile != null) {
      loadedFontFamily =
          await CustomFontService.loadInstalledFont(savedFontFile);
    }
  } catch (e) {
    debugPrint('Btmus startup: custom font load failed, using built-ins: $e');
  }

  // If the platform audio service cannot start, fall back to a direct
  // handler: in-app playback still works and the UI always renders.
  // This exact unguarded await caused the Android permanent white page.
  BttAudioHandler audioHandler;
  try {
    audioHandler = await AudioService.init(
      builder: () => BttAudioHandler(libraryRepo, store),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.ahmed.btmu.playback',
        androidNotificationChannelName: 'Btmus Playback',
        androidNotificationOngoing: true,
      ),
    );
  } catch (e) {
    debugPrint('Btmus startup: AudioService.init failed, direct handler: $e');
    audioHandler = BttAudioHandler(libraryRepo, store);
  }
  try {
    await audioHandler.initialize();
  } catch (e) {
    debugPrint('Btmus startup: audio handler initialize failed: $e');
  }

  // Phase 6 mods apply at startup (theme sea overrides + provider
  // registration/pruning), not only when Settings opens. Guarded: a
  // broken mod store never blocks the app or the library.
  unawaited(() async {
  try {
    final modStore = await ModStore.open();
    final state = await modStore.load();
    await ModRuntime(modStore, providerStore: SqfliteProviderStore(db))
        .applyAll(mods: state.mods, safeMode: state.safeMode);
  } catch (e) {
    debugPrint('Btmus startup: mods apply failed, core unaffected: $e');
  }
  }());

  runApp(
    ProviderScope(
      overrides: [
        audioHandlerProvider.overrideWithValue(audioHandler),
        themeVariantProvider.overrideWith((ref) => savedVariant),
        customFontFamilyProvider.overrideWith((ref) => loadedFontFamily),
      ],
      child: const BttMusicApp(),
    ),
  );
}
