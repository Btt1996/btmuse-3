import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/app.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/storage/secure_credentials_store.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/settings/custom_font_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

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
      loadedFontFamily = await CustomFontService.loadInstalledFont(savedFontFile);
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
        androidNotificationChannelName: 'Btt Music Playback',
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
