// Btmus 4.0 Home — design v2 (02-home.png / screens.html), real data only.
//
// Composition, top to bottom, exactly as approved: the shell's BT lockup
// and Sharbon overlay are global (not redrawn here), then the eyebrow
// "YOUR MUSIC, ALIVE", the big time-aware greeting in Instrument Serif/Inter, one
// CONTINUE LISTENING glass card (liquid-island thumb, title, artist,
// equalizer bars, blue-to-terracotta progress stream), and FLOATING IN
// YOUR LIBRARY — three island covers at staggered heights with title and
// artist under each. The old salon layout (night collection, shortcut
// boxes, For tonight list) is gone.
//
// Wiring kept: Continue shows the loaded track with its real progress,
// else the last played, else the newest; tapping it opens the player when
// it is the loaded track and plays it otherwise. Islands are drawn from
// recently played first, then favourites/most played, then newest —
// never invented titles — and tapping one plays it in library order. An
// empty library gets a quiet glass card and one honest door to Import.
// Videos / Smart Remix / Boost / History / Settings stay reachable in a
// quiet list below the fold, so the first viewport is pure v2.
import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/user_name.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/bt_flow_controls.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/app/widgets/staggered_entrance.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/library/playlist_picker_sheet.dart';
import 'package:btmu/features/history/playback_history_screen.dart';
import 'package:btmu/features/player/full_screen_player.dart';
import 'package:btmu/features/player/mini_player.dart'
    show btmusPlaybackProgress;
import 'package:btmu/features/settings/settings_screen.dart';
import 'package:btmu/features/smart_remix/smart_remix_screen.dart';
import 'package:btmu/features/videos/videos_screen.dart';

// v2 liquid palette (screens.html). The sea behind the shell already
// carries these; Home only needs them for the stream and the eq bars.
const _streamBlue = Color(0xFF9B2D86);
const _streamTerracotta = Color(0xFFD51240);
const _eqLight = Color(0xFFFF9BB0);
const _eqDeep = Color(0xFF6D2797);

/// Item 30: crimson plus on every Home song surface (Continue card +
/// floating islands) — same picker, dedup and honest counts as
/// Library rows. Home has no song *rows*; these are its song surfaces.
Future<void> _addHomeTrackToPlaylist(BuildContext context, Track track) async {
  final result = await showPlaylistPickerSheet(context, tracks: [track]);
  if (result == null || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(result.summary)),
  );
}

/// v2 glass: translucent ivory gradient (11% to 3.5%), hairline ivory
/// border, deep soft shadow. No blur — the living sea shows through.
BoxDecoration _v2Glass({double radius = 28}) {
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        BttColors.textPrimary.withValues(alpha: 0.11),
        BttColors.textPrimary.withValues(alpha: 0.035),
      ],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: BttColors.textPrimary.withValues(alpha: 0.16),
    ),
    boxShadow: const [
      BoxShadow(
        color: Color(0x73000000),
        blurRadius: 50,
        offset: Offset(0, 24),
      ),
    ],
  );
}

/// v2 eyebrow: 10.5 px, letterspaced, ivory at 62%.
class _Eyebrow extends StatelessWidget {
  final String text;

  const _Eyebrow(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: BttColors.textPrimary.withValues(alpha: 0.82),
            fontSize: 15,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
            height: 1.2,
          ),
    );
  }
}

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = ref.watch(libraryTracksProvider);
    final handler = ref.watch(audioHandlerProvider);

    void push(Widget screen) =>
        Navigator.of(context).push(BttPageRoute<void>(builder: (_) => screen));
    void goTab(int tab) =>
        ref.read(currentTabIndexProvider.notifier).state = tab;

    // The app theme carries the font, including the user's own.
    final homeTheme = Theme.of(context);

    return SeaBackground(
      child: Theme(
        data: homeTheme,
        child: SafeArea(top: false,
          bottom: false,
          child: CustomScrollView(
            // A swipe always registers, even when the sea is short.
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                // 24 sides (v2 hero 26 / cards 22), 14 top under the
                // shell lockup, 196 bottom clear of mini-player + bar.
                padding: const EdgeInsets.fromLTRB(24, 14, 24, 196),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    const _Eyebrow('Your music, alive'),
                    const SizedBox(height: 10),
                    const _Greeting(),
                    const SizedBox(height: 28),
                    tracksAsync.when(
                      loading: () => const _QuietCard(
                        child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ),
                      error: (err, _) => _QuietCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Your library could not be loaded.',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleMedium
                                  ?.copyWith(fontSize: 17),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '$err',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyMedium
                                  ?.copyWith(
                                    color: BttColors.textPrimary
                                        .withValues(alpha: 0.66),
                                    height: 1.45,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            _ImportCta(
                              label: 'Try again',
                              icon: Icons.refresh_rounded,
                              onTap: () =>
                                  ref.invalidate(libraryTracksProvider),
                            ),
                          ],
                        ),
                      ),
                      data: (all) => all.isEmpty
                          ? _EmptySea(
                              onImport: () => goTab(BttTab.importCenter))
                          : _Sea(tracks: all, handler: handler),
                    ),
                    const SizedBox(height: 40),
                    const _Eyebrow('More in Btmus'),
                    const SizedBox(height: 14),
                    Container(
                      decoration: _v2Glass(radius: 28),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 4),
                      child: Column(
                        children: [
                          _MoreRow(
                            icon: Icons.smart_display_outlined,
                            title: 'Videos',
                            subtitle: 'Kept apart from music',
                            onTap: () => push(const VideosScreen()),
                          ),
                          _MoreRow(
                            icon: Icons.auto_awesome_outlined,
                            title: 'Smart Remix',
                            subtitle: 'Equal-power DJ flow',
                            onTap: () => push(const SmartRemixScreen()),
                          ),
                          _MoreRow(
                            icon: Icons.graphic_eq_rounded,
                            title: 'Extreme Volume & Limiter',
                            subtitle: '100-300% soft-knee, peak-limited boost',
                            onTap: () => push(const AudioSettingsScreen()),
                          ),
                          _MoreRow(
                            icon: Icons.history_rounded,
                            title: 'Listening history',
                            subtitle: 'What the sea remembers',
                            onTap: () => push(const PlaybackHistoryScreen()),
                          ),
                          _MoreRow(
                            icon: Icons.tune_rounded,
                            title: 'Settings',
                            subtitle: 'Themes, Telegram, backup, storage',
                            last: true,
                            onTap: () => push(const SettingsScreen()),
                          ),
                        ],
                      ),
                    ),
                  ]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Greeting extends ConsumerWidget {
  const _Greeting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Ahmed 2026-12-25: greet the listener by the name they gave on
    // first use, not always Ahmed. Until it loads / is set, no name.
    final name = ref.watch(userNameProvider).name;
    final hour = DateTime.now().hour;
    final greeting = hour >= 5 && hour < 12
        ? 'Good morning,'
        : hour >= 12 && hour < 18
            ? 'Good afternoon,'
            : 'Good evening,';
    return Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          name == null ? greeting.replaceAll(',', '.') : '$greeting\n$name.',
          style: Theme.of(context).textTheme.displayLarge?.copyWith(
                fontSize: 36,
                height: 1.08,
                letterSpacing: -0.8,
                color: BttColors.textPrimary,
              ),
        ),
      ),
    );
  }
}

/// The populated sea: Continue Listening, then three floating islands.
class _Sea extends StatelessWidget {
  final List<Track> tracks;
  final BttAudioHandler handler;

  const _Sea({required this.tracks, required this.handler});

  void _play(Track track) {
    final index = tracks.indexWhere((t) => t.id == track.id);
    unawaited(handler.setTrackQueueAndPlay(
      tracks,
      initialIndex: index < 0 ? 0 : index,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final recentlyPlayed = tracks
        .where((t) => t.lastPlayedAtMs != null)
        .toList()
      ..sort(
          (a, b) => (b.lastPlayedAtMs ?? 0).compareTo(a.lastPlayedAtMs ?? 0));

    return StreamBuilder<Track?>(
      stream: handler.currentTrackStream,
      initialData: handler.currentTrack,
      builder: (context, snap) {
        final current = snap.data;
        final hero = current ??
            (recentlyPlayed.isNotEmpty ? recentlyPlayed.first : tracks.first);

        // Islands: recently played first, then favourites / most played,
        // then newest. The Continue track never floats twice.
        final byHabit = [...tracks]..sort((a, b) {
            if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
            if (a.playCount != b.playCount) {
              return b.playCount.compareTo(a.playCount);
            }
            return b.addedAtMs.compareTo(a.addedAtMs);
          });
        final islands = <Track>[];
        for (final t in [...recentlyPlayed, ...byHabit]) {
          if (t.id == hero.id) continue;
          if (islands.any((i) => i.id == t.id)) continue;
          islands.add(t);
          if (islands.length == 3) break;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ContinueCard(
              track: hero,
              isCurrent: current?.id == hero.id,
              handler: handler,
              onPlay: () => _play(hero),
            ),
            if (islands.isNotEmpty) ...[
              const SizedBox(height: 44),
              const _Eyebrow('Floating in your library'),
              const SizedBox(height: 16),
              _Islands(islands: islands, onPlay: _play),
            ],
          ],
        );
      },
    );
  }
}

/// CONTINUE LISTENING glass card (v2: radius 34, padding 20, 72 px island
/// thumb, eq bars, blue-to-terracotta stream). Real progress only when
/// this track is the loaded one; otherwise the stream rests empty rather
/// than inventing a position. Tap opens the player when loaded, plays
/// the track when it is not.
class _ContinueCard extends StatelessWidget {
  final Track track;
  final bool isCurrent;
  final BttAudioHandler handler;
  final VoidCallback onPlay;

  const _ContinueCard({
    required this.track,
    required this.isCurrent,
    required this.handler,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    if (!isCurrent) return _frame(context, state: null);
    return StreamBuilder<PlaybackState>(
      stream: handler.playbackState,
      builder: (context, snap) => _frame(context, state: snap.data),
    );
  }

  Widget _frame(BuildContext context, {required PlaybackState? state}) {
    final playing = isCurrent && (state?.playing ?? false);
    final progress = isCurrent
        ? btmusPlaybackProgress(
            track: track,
            state: state,
            mediaDuration: handler.mediaItem.value?.duration,
          )
        : 0.0;
    final theme = Theme.of(context).textTheme;

    void onTap() {
      if (isCurrent) {
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          enableDrag: false,
          builder: (_) => const FullScreenPlayer(),
        );
      } else {
        onPlay();
      }
    }

    return Semantics(
      button: true,
      label: isCurrent
          ? 'Open player: ${track.title} by ${track.artist}'
          : 'Play ${track.title} by ${track.artist}',
      child: BttPressScale(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(34),
            child: Container(
              decoration: _v2Glass(radius: 34),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const _Eyebrow('Continue listening'),
                  const SizedBox(height: 14),
                  LayoutBuilder(
                    builder: (_, box) => RepaintBoundary(
                      child: BttArtwork(
                        artworkPath: track.artworkPath,
                        artworkUrl: track.artworkUrl,
                        seed: track.id,
                        size: box.maxWidth,
                        radius: 22,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.titleMedium?.copyWith(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: BttColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              track.artist.trim().isEmpty
                                  ? 'Unknown artist'
                                  : track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.bodyMedium?.copyWith(
                                fontSize: 13,
                                color: BttColors.textPrimary
                                    .withValues(alpha: 0.82),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      RepaintBoundary(child: _EqBars(playing: playing)),
                      const SizedBox(width: 10),
                      BtFlowPlusButton(
                        semanticLabel: 'Add ${track.title} to playlist',
                        onPressed: () =>
                            _addHomeTrackToPlaylist(context, track),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _Stream(progress: progress),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Five blue eq bars (v2 heights 9/17/12/20/8). They breathe only while
/// the track is actually playing; paused or not loaded, they rest dim.
class _EqBars extends StatefulWidget {
  final bool playing;

  const _EqBars({required this.playing});

  @override
  State<_EqBars> createState() => _EqBarsState();
}

class _EqBarsState extends State<_EqBars> with SingleTickerProviderStateMixin {
  static const _rest = [9.0, 17.0, 12.0, 20.0, 8.0];
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_EqBars old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing) _sync();
  }

  void _sync() {
    final animate = widget.playing && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 20,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value * math.pi * 2;
          return Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < _rest.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Container(
                  width: 3.5,
                  height: widget.playing
                      ? 7 + (math.sin(t * 2.2 + i * 1.4).abs() * 13)
                      : _rest[i],
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [_eqLight, _eqDeep],
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// The progress stream: 5 px, ivory track, blue-to-terracotta fill with
/// a terracotta glow (v2 .mini-stream).
class _Stream extends StatelessWidget {
  final double progress;

  const _Stream({required this.progress});

  @override
  Widget build(BuildContext context) {
    final value = progress.clamp(0.0, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: Stack(
        children: [
          Container(
            height: 5,
            color: BttColors.textPrimary.withValues(alpha: 0.16),
          ),
          if (value > 0)
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value,
              child: Container(
                height: 5,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [_streamBlue, _streamTerracotta],
                  ),
                  borderRadius: BorderRadius.circular(3),
                  boxShadow: [
                    BoxShadow(
                      color: _streamTerracotta.withValues(alpha: 0.75),
                      blurRadius: 14,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Three island covers at v2 stagger (0 / 18 / 6 px), title and artist
/// under each. Island width is whatever three across leaves, so a short
/// library still floats at the same size.
class _Islands extends StatelessWidget {
  final List<Track> islands;
  final ValueChanged<Track> onPlay;

  const _Islands({required this.islands, required this.onPlay});

  static const _stagger = [0.0, 18.0, 6.0];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 32) / 3;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < islands.length; i++) ...[
              if (i > 0) const SizedBox(width: 16),
              Padding(
                padding: EdgeInsets.only(top: _stagger[i % _stagger.length]),
                child: StaggeredEntrance(
                  index: i,
                  key: ValueKey(islands[i].id),
                  child: BttPressScale(
                    child: GestureDetector(
                      onTap: () => onPlay(islands[i]),
                      child: SizedBox(
                        width: width,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius:
                                        BorderRadius.circular(width * 0.38),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x80000000),
                                        blurRadius: 38,
                                        offset: Offset(0, 20),
                                      ),
                                    ],
                                  ),
                                  child: BttArtwork(
                                    artworkPath: islands[i].artworkPath,
                                    artworkUrl: islands[i].artworkUrl,
                                    seed: islands[i].id,
                                    size: width,
                                    radius: width * 0.38,
                                  ),
                                ),
                                Positioned(
                                  top: 2,
                                  right: 2,
                                  child: BtFlowPlusButton(
                                    semanticLabel:
                                        'Add ${islands[i].title} to playlist',
                                    onPressed: () =>
                                        _addHomeTrackToPlaylist(
                                            context, islands[i]),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              islands[i].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.titleMedium?.copyWith(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: BttColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              islands[i].artist.trim().isEmpty
                                  ? 'Unknown artist'
                                  : islands[i].artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.bodyMedium?.copyWith(
                                fontSize: 11.5,
                                color: BttColors.textPrimary
                                    .withValues(alpha: 0.6),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _MoreRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool last;
  final VoidCallback onTap;

  const _MoreRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.last = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(
                  bottom: BorderSide(
                    color: BttColors.textPrimary.withValues(alpha: 0.1),
                  ),
                ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: BttColors.textPrimary.withValues(alpha: 0.85),
              size: 20,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.titleMedium?.copyWith(
                      fontSize: 14.5,
                      color: BttColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.bodyMedium?.copyWith(
                      fontSize: 11.5,
                      color: BttColors.textPrimary.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: BttColors.textPrimary.withValues(alpha: 0.55),
              size: 19,
            ),
          ],
        ),
      ),
    );
  }
}

/// Quiet glass card for loading / error / empty, in the Continue card's
/// place so the composition never jumps.
class _QuietCard extends StatelessWidget {
  final Widget child;

  const _QuietCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: _v2Glass(radius: 34),
      padding: const EdgeInsets.all(24),
      child: child,
    );
  }
}

/// Terracotta pill CTA (v2 gradient #e0704f to #C04D36).
class _ImportCta extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _ImportCta({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(26),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [_streamTerracotta, Color(0xFFC04D36)],
            ),
            borderRadius: BorderRadius.circular(26),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFC04D36).withValues(alpha: 0.5),
                blurRadius: 36,
                offset: const Offset(0, 16),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 19, color: BttColors.textPrimary),
              const SizedBox(width: 9),
              Text(
                label,
                style: TextStyle(
                  color: BttColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// No tracks yet: the sea is dressed, the music is not invented.
class _EmptySea extends StatelessWidget {
  final VoidCallback onImport;

  const _EmptySea({required this.onImport});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return _QuietCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const _Eyebrow('Continue listening'),
          const SizedBox(height: 16),
          Text(
            'Your sea is quiet.',
            style: theme.displayMedium?.copyWith(
              fontSize: 30,
              color: BttColors.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            PlatformCopy.current.homeEmptyImportHint,
            style: theme.bodyMedium?.copyWith(
              fontSize: 14,
              height: 1.45,
              color: BttColors.textPrimary.withValues(alpha: 0.66),
            ),
          ),
          const SizedBox(height: 20),
          _ImportCta(
            label: 'Import your music',
            icon: Icons.download_rounded,
            onTap: onImport,
          ),
        ],
      ),
    );
  }
}
