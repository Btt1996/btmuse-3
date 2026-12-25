// App-wide providers. 3.2 removed the identification/discovery engines,
// their provider zoo, backend config and download manager with the screens
// that used them: what remains is the library, playback, Telegram (the
// import path that works) and shell state.
import 'package:flutter/material.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/sea/cover_colour.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/core/deep_link.dart';
import 'package:btmu/core/networking/api_client.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/storage/secure_credentials_store.dart';
import 'package:btmu/data/models/audio_settings.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/smart_remix_config.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/telegram/bot_link_service.dart';
import 'package:btmu/features/telegram/telegram_service.dart';

final localDatabaseProvider =
    Provider<LocalDatabase>((ref) => LocalDatabase.instance);

final credentialsStoreProvider =
    Provider<SecureCredentialsStore>((ref) => SecureCredentialsStore());

/// The one HTTP client (Telegram Bot API, playlist-match metadata).
/// No backend URL, no keys, nothing to configure.
final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) => LibraryRepository(ref.watch(localDatabaseProvider)),
);

final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => PlaylistRepository(ref.watch(localDatabaseProvider)),
);

final audioHandlerProvider = Provider<BttAudioHandler>((ref) {
  throw UnimplementedError(
      'BttAudioHandler must be overridden in ProviderScope at startup.');
});

final libraryTracksProvider = FutureProvider<List<Track>>((ref) async {
  return ref.watch(libraryRepositoryProvider).getAllTracks();
});

final storageStatsProvider = FutureProvider<LibraryStorageStats>((ref) async {
  ref.watch(libraryTracksProvider);
  return ref.watch(libraryRepositoryProvider).getStorageStats();
});

final playlistsProvider = FutureProvider<List<Playlist>>((ref) async {
  return ref.watch(playlistRepositoryProvider).getAllPlaylists();
});

final telegramServiceProvider = Provider<TelegramService>(
  (ref) => TelegramService(
    ref.watch(apiClientProvider),
    ref.watch(libraryRepositoryProvider),
  ),
);

/// Bot-link import: sends a media link to the user's download bot and
/// polls for the files it returns. Separate service from the sync bot —
/// separate token, separate screen.
final botLinkServiceProvider = Provider<BotLinkImportService>(
  (ref) => BotLinkImportService(
    ref.watch(apiClientProvider),
    ref.watch(telegramServiceProvider),
  ),
);

/// Native bridge (`btmu/native_bridge` channel): deep links in, external
/// URLs out. Incoming links land in [pendingDeepLinkActionProvider],
/// which `DeepLinkBootstrap` (lib/app/app.dart) consumes.
final nativeBridgeProvider = Provider<BttNativeBridge>((ref) {
  return BttNativeBridge(
    onLink: (raw) {
      ref.read(pendingDeepLinkActionProvider.notifier).state =
          parseBttDeepLink(raw);
    },
  );
});

/// The latest unhandled deep-link action, or null. Set by the native
/// bridge; cleared by `DeepLinkBootstrap` after handling.
final pendingDeepLinkActionProvider =
    StateProvider<BttDeepLinkAction?>((ref) => null);

final audioSettingsProvider = StateProvider<AudioSettings>((ref) {
  return ref.watch(audioHandlerProvider).audioSettings;
});

final smartRemixConfigProvider = StateProvider<SmartRemixConfig>((ref) {
  return const SmartRemixConfig();
});

/// Global bottom-tab indices inside AppShell.
///
/// 4.0 design v2 order — Home, Library, Import, Settings (centre play
/// disc in the pill). Connect is pushed from Import/Home; Playlists
/// lives inside Library.
abstract final class BttTab {
  static const int home = 0;
  static const int library = 1;
  static const int importCenter = 2;
  static const int settings = 3;
}

/// Sharbon on/off, persisted by Settings under 'sharbon_enabled'.
final sharbonEnabledProvider = StateProvider<bool>((ref) => true);

/// Global bottom-tab navigation index inside AppShell.
final currentTabIndexProvider = StateProvider<int>((ref) => BttTab.home);

/// The Library segment (Tracks / Favorites / Artists / Albums /
/// Playlists), as shell state so Home's Favourites shortcut can land on
/// Favourites, not just on the Library tab.
final librarySegmentProvider = StateProvider<String>((ref) => 'Tracks');

/// Active theme variant. Loaded from preferences in `main.dart` before
/// the first frame; Settings writes it (and persists it) when the user
/// picks a theme. `BttMusicApp` watches this and rebuilds the
/// MaterialApp with the matching theme.
final themeVariantProvider =
    StateProvider<BttThemeVariant>((ref) => BttThemeVariant.signature);

/// Loaded custom font family: `CustomFontService.familyName` when a
/// user-imported font loaded at startup, null for the built-in fonts.
/// `BttMusicApp` passes it to `BttTheme.buildDarkTheme`.
final customFontFamilyProvider = StateProvider<String?>((ref) => null);

/// Current track, seeded with the handler's loaded track so the sea
/// (and anything else watching) is correct on the first frame, then
/// following every track change.
final currentTrackProvider = StreamProvider<Track?>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.currentTrack;
  yield* handler.currentTrackStream;
});

/// Whether playback is actually playing (not merely loaded/paused).
/// The living sea drifts only while this is true.
final isPlayingProvider = StreamProvider<bool>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.playbackState.value.playing;
  yield* handler.playbackState.map((state) => state.playing).distinct();
});

/// Dominant colour of the current track's cover, extracted once per
/// track change from the local artwork file and cached per track id
/// + artwork path (cover_colour.dart). Null when there is no track,
/// no cover, only remote artwork (never fetched just for colour), or
/// the cover is unreadable — the sea then uses the deep-sea field.
/// While a new cover extracts, Riverpod keeps the previous colour,
/// so the sea cross-fades cover-to-cover with no intermediate cut.
final coverColourProvider = FutureProvider<Color?>((ref) async {
  final Track? track = ref.watch(currentTrackProvider).value;
  if (track == null) return null;
  final CoverRgb? rgb = await CoverColourCache.instance.colourFor(
    trackId: track.id,
    artworkPath: track.artworkPath,
    artworkUrl: track.artworkUrl,
  );
  if (rgb == null) return null;
  return Color.fromARGB(255, rgb.r, rgb.g, rgb.b);
});
