import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/perf/scroll_activity.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/folding_nav_bar.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/app/shell/opening_lockup.dart';
import 'package:btmu/app/user_name.dart';
import 'package:btmu/app/sharbon/sharbon_engine.dart';
import 'package:btmu/app/sharbon/sharbon_overlay.dart';
import 'package:btmu/app/sharbon/sharbon_signals.dart';
import 'package:btmu/core/deep_link.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/connect/connect_offer_dialog.dart';
import 'package:btmu/features/connect/connect_providers.dart';
import 'package:btmu/features/home/home_screen.dart';
import 'package:btmu/features/import_center/import_center_screen.dart';
import 'package:btmu/features/library/library_screen.dart';
import 'package:btmu/features/player/mini_player.dart';
import 'package:btmu/features/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class BttMusicApp extends ConsumerWidget {
  const BttMusicApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // v3.0.5, items 9 + 12: the theme (palette + layout) and the custom
    // font are live state — changing either in Settings rebuilds the app
    // immediately, no restart. applyVariant keeps the BttColors statics
    // (used directly by screens) in sync with the provider.
    final variant = ref.watch(themeVariantProvider);
    final customFontFamily = ref.watch(customFontFamilyProvider);
    BttColors.applyVariant(variant);
    return MaterialApp(
      title: 'Btmus',
      debugShowCheckedModeBanner: false,
      theme: BttTheme.buildDarkTheme(
        variant: variant,
        customFontFamily: customFontFamily,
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
            final brightness = MediaQuery.platformBrightnessOf(context);
            return Stack(
              children: [
                ColoredBox(
                  color: brightness == Brightness.dark
                      ? const Color(0xFF0A0A09)
                      : SeaRecipe.paleBase,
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
                if (child != null)
                  Padding(
                    // Clearance for the bigger corner lockup: logo 44 +
                    // stepped-down signature ends ~62 below the safe top.
                    padding: EdgeInsets.only(
                        top: MediaQuery.paddingOf(context).top + 88),
                    child: child,
                  ),
                const FirstUseNameOverlay(),
                const OpeningLockup(),
              ],
            );
          },
        );
      },
      home: const DeepLinkBootstrap(child: AppShell()),
    );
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
  final SharbonEngine _sharbon = SharbonEngine();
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
    _sharbon.dispose();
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
              child: IndexedStack(
                index: tabIdx,
                children: _screens,
              ),
            ),
            // Sharbon overlay: real playback/folded state, never blocks UI.
            if (ref.watch(sharbonEnabledProvider))
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _barAnimation,
                  builder: (context, _) {
                    final handler = ref.watch(audioHandlerProvider);
                    return StreamBuilder<PlaybackState>(
                      stream: handler.playbackState,
                      builder: (context, snap) =>
                          ValueListenableBuilder<SharbonModSettings>(
                        valueListenable: sharbonModSettings,
                        builder: (context, charbon, _) {
                          _sharbon.applyModSettings(charbon);
                          return ValueListenableBuilder<int>(
                            valueListenable: sharbonBusyCount,
                            builder: (context, busyCount, _) =>
                                ValueListenableBuilder<int>(
                              valueListenable: sharbonConnectingCount,
                              builder: (context, connCount, _) =>
                                  SharbonOverlay(
                                busy: busyCount > 0,
                                connecting: connCount > 0,
                                engine: _sharbon,
                                playing: snap.data?.playing ?? false,
                                hasTrack: handler.currentTrack != null,
                                folded: _barAnimation.value < 0.5,
                                size: 76 * charbon.sizeScale,
                                homePoint: const SharbonPoint(0.84, 0.76),
                                progress: handler.currentTrack == null
                                    ? 0
                                    : btmusPlaybackProgress(
                                        track: handler.currentTrack!,
                                        state: snap.data,
                                        mediaDuration:
                                            handler.mediaItem.value?.duration,
                                      ),
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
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
                      ClipRect(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          heightFactor: t,
                          child: Opacity(
                            opacity: ((t - 0.2) / 0.8).clamp(0.0, 1.0),
                            child: IgnorePointer(
                              ignoring: t < 0.5,
                              child: miniPlayer,
                            ),
                          ),
                        ),
                      ),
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
    FoldingNavDestination(
      tabIndex: BttTab.home,
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home',
    ),
    FoldingNavDestination(
      tabIndex: BttTab.library,
      icon: Icons.library_music_outlined,
      selectedIcon: Icons.library_music_rounded,
      label: 'Library',
    ),
    FoldingNavDestination(
      tabIndex: BttTab.importCenter,
      icon: Icons.download_outlined,
      selectedIcon: Icons.download_rounded,
      label: 'Import',
    ),
    FoldingNavDestination(
      tabIndex: BttTab.settings,
      icon: Icons.wb_sunny_outlined,
      selectedIcon: Icons.wb_sunny_rounded,
      label: 'Settings',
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
