import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/perf/scroll_activity.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/folding_nav_bar.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/shell/opening_lockup.dart';
import 'package:btmu/app/user_name.dart';
import 'package:btmu/app/sharbon/charbon_ink_overlay.dart';
import 'package:btmu/app/sharbon/sharbon_engine.dart' show SharbonModSettings;
import 'package:btmu/app/sharbon/sharbon_overlay.dart' show sharbonModSettings;
import 'package:btmu/core/deep_link.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/connect/connect_offer_dialog.dart';
import 'package:btmu/features/connect/connect_providers.dart';
import 'package:btmu/features/home/home_screen.dart';
import 'package:btmu/features/import_center/import_center_screen.dart';
import 'package:btmu/features/library/library_screen.dart';
import 'package:btmu/features/player/full_screen_player.dart';
import 'package:btmu/features/player/mini_player.dart';
import 'package:btmu/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BttMusicApp extends ConsumerStatefulWidget {
  const BttMusicApp({super.key});

  @override
  ConsumerState<BttMusicApp> createState() => _BttMusicAppState();
}

class _BttMusicAppState extends ConsumerState<BttMusicApp>
    with WidgetsBindingObserver {
  /// Item 1: the header melts into every screen and hides ONLY over
  /// the fullscreen player. The observer flips this when that sheet
  /// is the top route.
  final ValueNotifier<bool> _playerSheetUp = ValueNotifier<bool>(false);
  late final _ChromeRouteObserver _chromeObserver =
      _ChromeRouteObserver(_playerSheetUp);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Item 16/18 shared contract: load persisted choices once.
    unawaited(BtThemeChoice.load());
    unawaited(BtResourceMode.load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playerSheetUp.dispose();
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    // 'system' theme follows the phone live.
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    // v3.0.5, items 9 + 12: the theme (palette + layout) and the custom
    // font are live state — changing either in Settings rebuilds the app
    // immediately, no restart. applyVariant keeps the BttColors statics
    // (used directly by screens) in sync with the provider.
    final variant = ref.watch(themeVariantProvider);
    final customFontFamily = ref.watch(customFontFamilyProvider);
    return ValueListenableBuilder<String>(
      valueListenable: BtThemeChoice.choice,
      builder: (context, _, __) {
        // Item 18 choice is stored, but light/system are SAFELY
        // GATED to deep-sea dark for now (Ahmed device test
        // 2026-12-25: pale sea + ivory ink = washed-out unreadable
        // Home). The app must always open readable deep-sea,
        // whatever the phone's system brightness. Ungate only
        // after every screen's ink is audited for light contrast.
        const brightness = Brightness.dark;
        BttColors.applyVariant(variant, brightness: brightness);
        return MaterialApp(
          title: 'Btmus',
          debugShowCheckedModeBanner: false,
          navigatorObservers: [_chromeObserver],
          theme: BttTheme.buildTheme(
            variant: variant,
            customFontFamily: customFontFamily,
            brightness: brightness,
          ),
          builder: (context, child) {
            // Btmus 4.0 shell: living sea behind everything, opening lockup
            // glides to the top corner and stays. Sea dominant follows tab.
            return Consumer(
              builder: (context, ref, _) {
                final tab = ref.watch(currentTabIndexProvider);
                final page = switch (tab) {
                  BttTab.library => SeaPage.library,
                  BttTab.importCenter => SeaPage.importPage,
                  BttTab.settings => SeaPage.settings,
                  _ => SeaPage.home,
                };
                // Sea wiring (2026-12-25): cover dominant colour while a
                // track is loaded, drift only while playing, whole field
                // inverted by the SYSTEM brightness (pale muted fluid in
                // light mode — never bright white/paper).
                final track = ref.watch(currentTrackProvider).value;
                final playing = ref.watch(isPlayingProvider).value ?? false;
                final coverColour = ref.watch(coverColourProvider).value;
                // Sea follows the CHOSEN brightness (item 18), so light
                // choice gets the pale sea even on a dark-mode phone.
                return Stack(
                  children: [
                    const Positioned.fill(
                      child: ColoredBox(color: Color(0xFF052138)),
                    ),
                    Positioned.fill(
                      child: LivingSea(
                        page: page,
                        coverColour: coverColour,
                        hasCurrentTrack: track != null,
                        playing: playing,
                        brightness: brightness,
                      ),
                    ),
                    // NO clearance padding here: padding the Navigator
                    // inset every route/sheet (player top band U6,
                    // empty top field U1). Clearance lives in
                    // AppShell around the tab screens only.
                    if (child != null) child,
                    // Item 1: always on screen, hidden only over the
                    // fullscreen player sheet.
                    // Positioned.fill MUST be the direct Stack child:
                    // OpeningLockup used to return Positioned.fill
                    // itself, wrapped here in IgnorePointer/Visibility
                    // -> ParentDataWidget misuse -> release
                    // RenderErrorBox pale-grey veil + total touch
                    // death (Ahmed 2026-12-25, root cause via Gemini).
                    ValueListenableBuilder<bool>(
                      valueListenable: _playerSheetUp,
                      builder: (context, playerUp, _) => Positioned.fill(
                        child: IgnorePointer(
                          ignoring: playerUp,
                          child: Visibility(
                            visible: !playerUp,
                            child: const OpeningLockup(),
                          ),
                        ),
                      ),
                    ),
                    // Onboarding above chrome: nothing may veil or
                    // block its field/button (Ahmed 2026-12-25 touch
                    // death). Charbon stays above it, body-box only.
                    const FirstUseNameOverlay(),
                    // Charbon (items 8+17): above the Navigator so he
                    // is on TOP inside the fullscreen player too,
                    // smaller there; hit-test only his body box.
                    if (ref.watch(sharbonEnabledProvider))
                      Positioned.fill(
                        child: ValueListenableBuilder<bool>(
                          valueListenable: _playerSheetUp,
                          builder: (context, playerUp, _) {
                            final target = playerUp ? 0.65 : 1.0;
                            if (charbonContextScale.value != target) {
                              WidgetsBinding.instance
                                  .addPostFrameCallback((_) {
                                charbonContextScale.value = target;
                              });
                            }
                            return ValueListenableBuilder<SharbonModSettings>(
                              valueListenable: sharbonModSettings,
                              builder: (context, charbon, _) =>
                                  CharbonInkOverlay(
                                      sizeScale: charbon.sizeScale),
                            );
                          },
                        ),
                      ),
                  ],
                );
              },
            );
          },
          home: const DeepLinkBootstrap(child: AppShell()),
        );
      },
    );
  }
}

/// Tracks the route stack so the chrome header can hide over the
/// fullscreen player only (item 1). The player is pushed as an
/// unnamed modal sheet by slice B; a route named
/// 'bt-fullscreen-player' is honoured first, otherwise the sheet's
/// builder result type decides (widget construction only, guarded).
class _ChromeRouteObserver extends NavigatorObserver {
  _ChromeRouteObserver(this.playerSheetUp);
  final ValueNotifier<bool> playerSheetUp;
  final List<Route<dynamic>> _stack = [];

  void _sync() {
    var up = false;
    if (_stack.isNotEmpty) {
      final top = _stack.last;
      if (top.settings.name == 'bt-fullscreen-player') {
        up = true;
      } else if (top is ModalBottomSheetRoute) {
        try {
          final ctx = top.navigator?.context;
          if (ctx != null) up = top.builder(ctx) is FullScreenPlayer;
        } catch (_) {
          up = false;
        }
      }
    }
    if (playerSheetUp.value != up) playerSheetUp.value = up;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.add(route);
    _sync();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _sync();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _stack.remove(route);
    _sync();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _stack.remove(oldRoute);
    if (newRoute != null) _stack.add(newRoute);
    _sync();
  }
}

/// Handles every link that reaches the app from outside (v3.0.5, batch 2,
/// item 13): Siri deep links.
///
/// Deep links arrive through the native bridge as [BttDeepLinkAction]s
/// (see [parseBttDeepLink]); this widget consumes them one at a time and
/// performs the side effect — navigation or playback. Unknown links are
/// ignored. A Siri request for a playlist that does not exist does
/// nothing: playback is never faked.
class DeepLinkBootstrap extends ConsumerStatefulWidget {
  final Widget child;

  const DeepLinkBootstrap({super.key, required this.child});

  @override
  ConsumerState<DeepLinkBootstrap> createState() => _DeepLinkBootstrapState();
}

class _DeepLinkBootstrapState extends ConsumerState<DeepLinkBootstrap>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Instantiate the bridge (registers the onLink handler) and handle
    // a cold-launch link.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleInitialLink();
      unawaited(_importSharedInbox());
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 4.2: a file shared while Btmus was already open lands in the App
    // Group inbox when the app comes back to the foreground.
    if (state == AppLifecycleState.resumed) {
      unawaited(_importSharedInbox());
    }
  }

  /// Imports audio files the Share Extension dropped into the App Group
  /// inbox (group.com.ahmed.btmu/share_inbox). Each goes through the
  /// normal LibraryRepository.importFile path (magic bytes, SHA-256
  /// dedup, artwork). Successfully imported or duplicate files are
  /// removed from the inbox; failures stay for the next attempt.
  Future<void> _importSharedInbox() async {
    try {
      final bridge = ref.read(nativeBridgeProvider);
      final paths = await bridge.sharedInboxPaths();
      if (paths.isEmpty) return;
      final repo = ref.read(libraryRepositoryProvider);
      var imported = 0;
      var handled = 0;
      for (final path in paths) {
        final file = File(path);
        if (!await file.exists()) continue;
        try {
          final base = path.split(Platform.pathSeparator).last;
          final name =
              base.contains('-') ? base.substring(base.indexOf('-') + 1) : base;
          final dot = name.lastIndexOf('.');
          final rawTitle = dot > 0 ? name.substring(0, dot) : name;
          await repo.importFileIntoLibrary(
            sourceFile: file,
            rawTitle: rawTitle,
            sourceProvider: 'share_extension',
            deleteSourceAfterCopy: true,
          );
          imported++;
          handled++;
        } on DuplicateTrackFailure {
          // Already in the library: drop the shared copy.
          if (await file.exists()) await file.delete();
          handled++;
        } catch (_) {
          // Unreadable/not audio: leave it, another share can retry.
        }
      }
      if (handled > 0) {
        ref.invalidate(libraryTracksProvider);
        if (mounted && imported > 0) {
          // Quiet: the library updates itself; no snackbar over playback.
        }
      }
    } catch (_) {
      // App Group / channel unavailable (tests, Android): nothing to do.
    }
  }

  Future<void> _handleInitialLink() async {
    final raw = await ref.read(nativeBridgeProvider).getInitialLink();
    if (raw != null && raw.isNotEmpty && mounted) {
      ref.read(pendingDeepLinkActionProvider.notifier).state =
          parseBttDeepLink(raw);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BttDeepLinkAction?>(pendingDeepLinkActionProvider, (_, action) {
      if (action != null) {
        ref.read(pendingDeepLinkActionProvider.notifier).state = null;
        _handleAction(action);
      }
    });
    return widget.child;
  }

  Future<void> _handleAction(BttDeepLinkAction action) async {
    switch (action) {
      case SiriPlayDeepLink(:final shuffle):
        await _playSiri(shuffle: shuffle, playlistName: null);
      case SiriPlaylistDeepLink(:final playlistName):
        await _playSiri(shuffle: false, playlistName: playlistName);
      case UnknownDeepLink():
        break;
    }
  }

  Future<void> _playSiri({
    required bool shuffle,
    required String? playlistName,
  }) async {
    final handler = ref.read(audioHandlerProvider);
    if (playlistName != null) {
      final playlists =
          await ref.read(playlistRepositoryProvider).getAllPlaylists();
      final match = playlists
          .where((pl) =>
              pl.name.trim().toLowerCase() == playlistName.trim().toLowerCase())
          .toList();
      if (match.isEmpty) return;
      final ids = match.first.trackIds;
      if (ids.isEmpty) return;
      final all = await ref.read(libraryRepositoryProvider).getAllTracks();
      final byId = {for (final t in all) t.id: t};
      final tracks =
          [for (final id in ids) byId[id]].whereType<Track>().toList();
      if (tracks.isEmpty) return;
      if (shuffle) {
        await handler.setShuffleMode(AudioServiceShuffleMode.all);
      }
      await handler.setTrackQueueAndPlay(tracks, sourceLabel: playlistName);
      return;
    }
    if (shuffle) {
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
    }
    if (handler.currentTrack != null) {
      await handler.play();
    } else if (handler.currentTracks.isNotEmpty) {
      await handler.playTrackAtIndex(0);
    }
  }
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  // 4.0 v2: Home, Library, Import, Settings. Connect pushed.
  static const _screens = <Widget>[
    HomeScreen(),
    LibraryScreen(),
    ImportCenterScreen(),
    SettingsScreen(),
  ];

  /// Folding bar (3.2 deterministic): one state machine, one animation. The mini-player
  /// and the bar are driven by this same controller, so nothing jumps —
  /// the strip sinks and fades as the pill closes into its circle, and
  /// the circle carries the gradient playback arc.
  final FoldingBarController _folding = FoldingBarController();
  late final AnimationController _barAnimation;

  @override
  void initState() {
    super.initState();
    _barAnimation = AnimationController(
      vsync: this,
      value: 1.0, // first launch shows the navigation, never a mystery dot
      duration: BttMotion.foldDuration,
    );
    _folding.addListener(_syncBarAnimation);
    // Btmus Connect (3.1): start after the first frame, fully guarded.
    // A no-op without a permanent ID; never blocks the UI, never awaited
    // in main().
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startConnect());
      unawaited(_loadSharbon());
    });
  }

  Future<void> _loadSharbon() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        ref.read(sharbonEnabledProvider.notifier).state =
            prefs.getBool('sharbon_enabled') ?? true;
      }
    } catch (_) {}
  }

  Future<void> _startConnect() async {
    try {
      await ref.read(connectServiceProvider).startIfConfigured();
    } catch (_) {
      // Connect must never take the shell down with it.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _folding.reducedMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void dispose() {
    _folding.removeListener(_syncBarAnimation);
    _folding.dispose();
    _barAnimation.dispose();
    super.dispose();
  }

  void _syncBarAnimation() {
    final target = _folding.expanded ? 1.0 : 0.0;
    final duration = _folding.travelDuration;
    if (duration == Duration.zero) {
      _barAnimation.value = target; // reduced motion: instant, functional
      return;
    }
    final distance = (target - _barAnimation.value).abs();
    if (distance < 0.001) return;
    // Interruptible: a scroll mid-fold turns the bar around from where
    // it is, at the same speed, easeOutCubic, no bounce.
    _barAnimation.animateTo(
      target,
      duration: duration * distance,
      curve: BttMotion.foldCurve,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabIdx =
        ref.watch(currentTabIndexProvider).clamp(0, _screens.length - 1);
    final songPlaying = ref.watch(isPlayingProvider).value ?? false;
    if (charbonSongPlaying.value != songPlaying) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        charbonSongPlaying.value = songPlaying;
      });
    }

    // 3.2 Connect push consent from anywhere: one listener around the
    // home scaffold (static guard in the dialog keeps it to one dialog
    // even though Connect screens mount their own). Backgrounded app =
    // the offer times out unanswered; no notification machinery in 3.2.
    return ConnectOfferListener(
      service: ref.watch(connectServiceProvider),
      child: Scaffold(
        body: Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                noteScrollNotification(n);
                return handleFoldingBarScroll(_folding, n);
              },
              child: Padding(
                // Melted-header clearance for tab screens only:
                // logo 40 + byline ~12 ends ~58 below safe top.
                padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top + 58),
                child: IndexedStack(
                  index: tabIdx,
                  children: _screens,
                ),
              ),
            ),
            // Mini-player + folding bar, one controller. Both stay inside
            // AppShell (below the Navigator) so the Hero artwork morph to
            // FullScreenPlayer keeps working; the mini-player is never
            // removed from the tree, only folded away.
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: AnimatedBuilder(
                animation: _barAnimation,
                child: MiniPlayer(
                  // Hold the bar open under the player sheet so the Hero
                  // always lands on a visible mini-player. On close it
                  // simply stays — no timer; the next scroll-stop folds it.
                  onPlayerOpened: _folding.holdExpanded,
                  onPlayerClosed: _folding.holdExpanded,
                ),
                builder: (context, miniPlayer) {
                  final t = _barAnimation.value.clamp(0.0, 1.0);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Item 12: the player bar is NOT part of the
                      // folding navigation — it stays always (while a
                      // track is loaded), whatever the nav does. Only
                      // swiping it out stops the music (mini_player,
                      // slice B); the nav below never swallows that
                      // gesture.
                      miniPlayer!,
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _FoldingBarWithProgress(
                          expansion: t,
                          selectedIndex: tabIdx,
                          onSelected: (idx) {
                            // One light tick per real tab change only.
                            if (idx != tabIdx) HapticFeedback.selectionClick();
                            ref.read(currentTabIndexProvider.notifier).state =
                                idx;
                            _folding.onTabSelected();
                          },
                          onExpandTap: () {
                            // Haptic on expand only — never on scroll/fold.
                            HapticFeedback.lightImpact();
                            _folding.expandByTap();
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The folding bar with the live playback progress for its folded arc,
/// read from the same handler streams as the mini-player.
class _FoldingBarWithProgress extends ConsumerWidget {
  final double expansion;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback onExpandTap;

  const _FoldingBarWithProgress({
    required this.expansion,
    required this.selectedIndex,
    required this.onSelected,
    required this.onExpandTap,
  });

  // Pill order v2 Home / Library / (play) / Import / Settings.
  static const _destinations = <FoldingNavDestination>[
    // Item 12: each tab its own colour identity when selected
    // (V2 family: deep-sea blue, glide green, MAGO crimson, beige).
    FoldingNavDestination(
      tabIndex: BttTab.home,
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home',
      identity: Color(0xFF0E5478),
    ),
    FoldingNavDestination(
      tabIndex: BttTab.library,
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
      label: 'Library',
      identity: Color(0xFF115C33),
    ),
    FoldingNavDestination(
      tabIndex: BttTab.importCenter,
      icon: Icons.download_outlined,
      selectedIcon: Icons.download_rounded,
      label: 'Import',
      identity: Color(0xFF6D172A),
    ),
    FoldingNavDestination(
      tabIndex: BttTab.settings,
      icon: Icons.wb_sunny_outlined,
      selectedIcon: Icons.wb_sunny_rounded,
      label: 'Settings',
      identity: Color(0xFFE5E1D6),
    ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    return StreamBuilder<Track?>(
      stream: handler.currentTrackStream,
      initialData: handler.currentTrack,
      builder: (context, trackSnap) {
        final track = trackSnap.data;
        if (track == null) return _bar(null);
        return StreamBuilder<PlaybackState>(
          stream: handler.playbackState,
          builder: (context, stateSnap) => _bar(
            btmusPlaybackProgress(
              track: track,
              state: stateSnap.data,
              mediaDuration: handler.mediaItem.value?.duration,
            ),
          ),
        );
      },
    );
  }

  Widget _bar(double? progress) => FoldingNavBar(
        expansion: expansion,
        selectedIndex: selectedIndex,
        destinations: _destinations,
        onSelected: onSelected,
        onExpandTap: onExpandTap,
        playbackProgress: progress,
      );
}
