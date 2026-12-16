// Btmus 3.2 Home — Noir Salon, mockup 01, with real data only.
//
// Music first: greeting by the clock, the real collection count, a
// full-bleed Continue Listening hero (the loaded track with its real
// progress, else the last played, else the newest), Library / Favourites /
// Connect glass shortcuts with real counts, recently played artwork, and a
// For tonight list drawn from favourites and play counts. No utility
// cards, no invented titles or numbers; an empty library gets a quiet
// salon and one honest door to Import. Videos, Smart Remix, Boost and
// Settings live in a small list at the foot — present, not shouting.
import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/platform_copy.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/btt_press_scale.dart';
import 'package:btmu/app/widgets/noir_salon.dart';
import 'package:btmu/app/widgets/staggered_entrance.dart';
import 'package:btmu/app/widgets/track_tile.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/history/playback_history_screen.dart';
import 'package:btmu/features/player/mini_player.dart'
    show btmusPlaybackProgress;
import 'package:btmu/features/settings/settings_screen.dart';
import 'package:btmu/features/smart_remix/smart_remix_screen.dart';
import 'package:btmu/features/videos/videos_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = ref.watch(libraryTracksProvider);
    final handler = ref.watch(audioHandlerProvider);
    final tracks = tracksAsync.valueOrNull;

    void push(Widget screen) =>
        Navigator.of(context).push(BttPageRoute<void>(builder: (_) => screen));
    void goTab(int tab) =>
        ref.read(currentTabIndexProvider.notifier).state = tab;

    return NoirBackground(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          // A swipe always registers, even when the salon is short.
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(22, 10, 22, 196),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  SalonHeader(actions: [
                    NoirIconButton(
                      icon: Icons.search_rounded,
                      tooltip: 'Search your library',
                      onPressed: () => goTab(BttTab.library),
                    ),
                    NoirIconButton(
                      icon: Icons.tune_rounded,
                      tooltip: 'Settings',
                      gold: true,
                      onPressed: () => push(const SettingsScreen()),
                    ),
                  ]),
                  const SizedBox(height: 22),
                  _Greeting(trackCount: tracks?.length),
                  const SizedBox(height: 18),
                  tracksAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (err, _) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('Error loading tracks: $err'),
                    ),
                    data: (all) => all.isEmpty
                        ? _EmptySalon(
                            onImport: () => goTab(BttTab.importCenter))
                        : _Salon(
                            tracks: all,
                            handler: handler,
                            onLibrary: () {
                              ref.read(librarySegmentProvider.notifier).state =
                                  'Tracks';
                              goTab(BttTab.library);
                            },
                            onFavourites: () {
                              ref.read(librarySegmentProvider.notifier).state =
                                  'Favorites';
                              goTab(BttTab.library);
                            },
                            onConnect: () => goTab(BttTab.connect),
                            onHistory: () =>
                                push(const PlaybackHistoryScreen()),
                            onFavoriteToggle: (track) async {
                              await ref
                                  .read(libraryRepositoryProvider)
                                  .toggleFavorite(track.id, !track.isFavorite);
                              ref.invalidate(libraryTracksProvider);
                            },
                          ),
                  ),
                  const SizedBox(height: 30),
                  const NoirSectionHeading('More in the salon'),
                  const SizedBox(height: 12),
                  Container(
                    decoration: noirGlassDecoration(radius: 24),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Column(
                      children: [
                        _SalonRow(
                          icon: Icons.smart_display_outlined,
                          title: 'Videos',
                          subtitle: 'Kept apart from music',
                          onTap: () => push(const VideosScreen()),
                        ),
                        _SalonRow(
                          icon: Icons.auto_awesome_outlined,
                          title: 'Smart Remix',
                          subtitle: 'Equal-power DJ flow',
                          onTap: () => push(const SmartRemixScreen()),
                        ),
                        _SalonRow(
                          icon: Icons.graphic_eq_rounded,
                          title: 'Extreme Volume & Limiter',
                          subtitle: '100-300% soft-knee, peak-limited boost',
                          onTap: () => push(const AudioSettingsScreen()),
                        ),
                        _SalonRow(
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
    );
  }
}

class _Greeting extends StatelessWidget {
  final int? trackCount;

  const _Greeting({required this.trackCount});

  @override
  Widget build(BuildContext context) {
    final now = salonGreeting(DateTime.now());
    final theme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoirEyebrow(now.eyebrow),
              const SizedBox(height: 8),
              Text(
                now.greeting,
                style: theme.displayLarge?.copyWith(fontSize: 34),
              ),
              ShaderMask(
                shaderCallback: (rect) => LinearGradient(
                  colors: [
                    BttColors.goldDeep,
                    BttColors.gold,
                    BttColors.goldBright,
                    BttColors.goldDeep,
                  ],
                ).createShader(rect),
                child: Text(
                  'Ahmed.',
                  style: theme.headlineSmall?.copyWith(
                    fontSize: 34,
                    height: 1.05,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (trackCount != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4, left: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  noirCount(trackCount!),
                  style: theme.headlineMedium?.copyWith(fontSize: 26),
                ),
                const SizedBox(height: 2),
                Text(
                  trackCount == 1 ? 'TRACK · OFFLINE' : 'TRACKS · OFFLINE',
                  style: theme.bodyMedium?.copyWith(
                    fontSize: 8.5,
                    letterSpacing: 1.8,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The populated salon: hero, shortcuts, recently played, for tonight.
class _Salon extends StatelessWidget {
  final List<Track> tracks;
  final BttAudioHandler handler;
  final VoidCallback onLibrary;
  final VoidCallback onFavourites;
  final VoidCallback onConnect;
  final VoidCallback onHistory;
  final ValueChanged<Track> onFavoriteToggle;

  const _Salon({
    required this.tracks,
    required this.handler,
    required this.onLibrary,
    required this.onFavourites,
    required this.onConnect,
    required this.onHistory,
    required this.onFavoriteToggle,
  });

  @override
  Widget build(BuildContext context) {
    final recentlyPlayed = tracks
        .where((t) => t.lastPlayedAtMs != null)
        .toList()
      ..sort(
          (a, b) => (b.lastPlayedAtMs ?? 0).compareTo(a.lastPlayedAtMs ?? 0));
    final favourites = tracks.where((t) => t.isFavorite).length;
    // For tonight: favourites first, then the most played, then the
    // newest — the library's own habits, nothing invented.
    final tonight = [...tracks]..sort((a, b) {
        if (a.isFavorite != b.isFavorite) return a.isFavorite ? -1 : 1;
        if (a.playCount != b.playCount) {
          return b.playCount.compareTo(a.playCount);
        }
        return b.addedAtMs.compareTo(a.addedAtMs);
      });

    return StreamBuilder<Track?>(
      stream: handler.currentTrackStream,
      initialData: handler.currentTrack,
      builder: (context, snap) {
        final current = snap.data;
        final hero = current ??
            (recentlyPlayed.isNotEmpty ? recentlyPlayed.first : tracks.first);
        final tonightRows =
            tonight.where((t) => t.id != hero.id).take(5).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Hero(
              track: hero,
              isCurrent: current?.id == hero.id,
              handler: handler,
              onPlayTrack: () => handler.setTrackQueueAndPlay(
                tracks,
                initialIndex: tracks
                    .indexWhere((t) => t.id == hero.id)
                    .clamp(0, tracks.length - 1),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _Shortcut(
                    icon: Icons.album_outlined,
                    iconColor: BttColors.gold,
                    title: 'Library',
                    subtitle: 'All yours',
                    onTap: onLibrary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Shortcut(
                    icon: Icons.favorite_border_rounded,
                    iconColor: BttColors.accentMagenta,
                    title: 'Favourites',
                    subtitle: favourites == 1
                        ? '1 track'
                        : '${noirCount(favourites)} tracks',
                    onTap: onFavourites,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Shortcut(
                    icon: Icons.devices_outlined,
                    iconColor: BttColors.accentViolet,
                    title: 'Connect',
                    subtitle: 'Your other phone',
                    onTap: onConnect,
                  ),
                ),
              ],
            ),
            if (recentlyPlayed.isNotEmpty) ...[
              const SizedBox(height: 26),
              NoirSectionHeading(
                'Recently played',
                trailing: GestureDetector(
                  onTap: onHistory,
                  child: const NoirEyebrow('See all'),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 176,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: recentlyPlayed.take(10).length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, idx) {
                    final t = recentlyPlayed[idx];
                    return StaggeredEntrance(
                      index: idx,
                      key: ValueKey(t.id),
                      child: BttPressScale(
                        child: GestureDetector(
                          onTap: () => handler.setTrackQueueAndPlay(
                            recentlyPlayed,
                            initialIndex: idx,
                          ),
                          child: SizedBox(
                            width: 132,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(20),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x4D07030E),
                                        blurRadius: 22,
                                        offset: Offset(0, 10),
                                      ),
                                    ],
                                  ),
                                  child: BttArtwork(
                                    artworkPath: t.artworkPath,
                                    artworkUrl: t.artworkUrl,
                                    seed: t.id,
                                    size: 132,
                                    radius: 20,
                                  ),
                                ),
                                const SizedBox(height: 9),
                                Text(
                                  t.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium
                                      ?.copyWith(fontSize: 13.5),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  t.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(fontSize: 11.5),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            if (tonightRows.isNotEmpty) ...[
              const SizedBox(height: 26),
              NoirSectionHeading(
                'For tonight',
                trailing: GestureDetector(
                  onTap: () => handler.setTrackQueueAndPlay(tracks),
                  child: const NoirEyebrow('Play all'),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: noirGlassDecoration(radius: 26),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Column(
                  children: [
                    for (final (i, track) in tonightRows.indexed) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          color: BttColors.borderSubtle.withValues(alpha: 0.7),
                        ),
                      TrackTile(
                        track: track,
                        isCurrent: current?.id == track.id,
                        onTap: () => handler.setTrackQueueAndPlay(
                          tonight,
                          initialIndex:
                              tonight.indexWhere((t) => t.id == track.id),
                        ),
                        onFavoriteToggle: () => onFavoriteToggle(track),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Continue Listening, full bleed. Real progress only when this track is
/// the loaded one; otherwise the cover, the name, and the gold disc.
class _Hero extends StatelessWidget {
  final Track track;
  final bool isCurrent;
  final BttAudioHandler handler;
  final VoidCallback onPlayTrack;

  const _Hero({
    required this.track,
    required this.isCurrent,
    required this.handler,
    required this.onPlayTrack,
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
    final theme = Theme.of(context).textTheme;
    final duration = noirDuration(track.durationSeconds);
    final position = state?.updatePosition ?? Duration.zero;
    final progress = isCurrent
        ? btmusPlaybackProgress(
            track: track,
            state: state,
            mediaDuration: handler.mediaItem.value?.duration,
          )
        : null;
    final leftSeconds = track.durationSeconds - position.inSeconds;

    void toggle() {
      if (!isCurrent) {
        onPlayTrack();
      } else if (playing) {
        handler.pause();
      } else {
        handler.play();
      }
    }

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          const height = 248.0;
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(30),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x5907030E),
                  blurRadius: 44,
                  offset: Offset(0, 22),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: Stack(
                children: [
                  BttArtwork(
                    artworkPath: track.artworkPath,
                    artworkUrl: track.artworkUrl,
                    seed: track.id,
                    width: width,
                    height: height,
                    radius: 30,
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            BttColors.bgObsidian.withValues(alpha: 0.05),
                            BttColors.bgObsidian.withValues(alpha: 0.42),
                            BttColors.bgObsidian.withValues(alpha: 0.9),
                          ],
                          stops: const [0.28, 0.62, 1],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 18,
                    top: 16,
                    child: Row(
                      children: [
                        _Badge(playing ? 'Now playing' : 'Continue listening',
                            dot: true),
                        const Spacer(),
                        if (track.format.isNotEmpty)
                          _Badge(track.format.toUpperCase()),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 18,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NoirEyebrow(track.artist, color: BttColors.goldBright),
                        const SizedBox(height: 5),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    track.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.displayMedium
                                        ?.copyWith(fontSize: 30),
                                  ),
                                  if (track.album.isNotEmpty &&
                                      track.album != 'Single') ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      track.album,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.bodyMedium?.copyWith(
                                        color: BttColors.textPrimary
                                            .withValues(alpha: 0.78),
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 14),
                            GoldDisc(
                              size: 58,
                              icon: playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              tooltip: playing ? 'Pause' : 'Play',
                              onTap: toggle,
                            ),
                          ],
                        ),
                        if (progress != null) ...[
                          const SizedBox(height: 14),
                          _GoldProgress(progress),
                          const SizedBox(height: 7),
                          Row(
                            children: [
                              Text(
                                  noirDuration(position.inSeconds) == ''
                                      ? '0:00'
                                      : noirDuration(position.inSeconds),
                                  style: _timeStyle(context)),
                              const Spacer(),
                              if (leftSeconds > 60)
                                Text(
                                  '${(leftSeconds / 60).round()} minutes left',
                                  style: _timeStyle(context,
                                      color: BttColors.gold),
                                ),
                              const Spacer(),
                              Text(duration, style: _timeStyle(context)),
                            ],
                          ),
                        ] else if (duration.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(duration,
                              style:
                                  _timeStyle(context, color: BttColors.gold)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  TextStyle? _timeStyle(BuildContext context, {Color? color}) =>
      Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: color ?? BttColors.textPrimary.withValues(alpha: 0.85),
        fontSize: 11.5,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

class _Badge extends StatelessWidget {
  final String text;
  final bool dot;

  const _Badge(this.text, {this.dot = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: BttColors.bgObsidian.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BttColors.gold.withValues(alpha: 0.36)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                  shape: BoxShape.circle, color: BttColors.goldBright),
            ),
            const SizedBox(width: 7),
          ],
          Text(
            text.toUpperCase(),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: BttColors.goldBright,
                  fontSize: 8.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2.2,
                ),
          ),
        ],
      ),
    );
  }
}

class _GoldProgress extends StatelessWidget {
  final double progress;

  const _GoldProgress(this.progress);

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Stack(
        children: [
          Container(height: 4, color: Colors.white.withValues(alpha: 0.22)),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: progress.clamp(0.0, 1.0),
            child: Container(
              height: 4,
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: [
                  BttColors.goldDeep,
                  BttColors.goldBright,
                  BttColors.gold,
                ]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _Shortcut({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          decoration: noirGlassDecoration(radius: 20),
          padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: iconColor, size: 20),
              const SizedBox(height: 9),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontSize: 13.5),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .bodyMedium
                    ?.copyWith(fontSize: 10.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SalonRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool last;
  final VoidCallback onTap;

  const _SalonRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.last = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 13),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(
                  bottom: BorderSide(
                      color: BttColors.borderSubtle.withValues(alpha: 0.7))),
        ),
        child: Row(
          children: [
            Icon(icon, color: BttColors.gold, size: 20),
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
                    style: Theme.of(context)
                        .textTheme
                        .titleMedium
                        ?.copyWith(fontSize: 14.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .bodyMedium
                        ?.copyWith(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: BttColors.textMuted, size: 19),
          ],
        ),
      ),
    );
  }
}

/// No tracks yet: the room is dressed, the music is not invented.
class _EmptySalon extends StatelessWidget {
  final VoidCallback onImport;

  const _EmptySalon({required this.onImport});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(30),
          child: Stack(
            children: [
              BttArtwork(
                seed: 'btmus-the-quiet-salon',
                width: constraints.maxWidth,
                height: 280,
                radius: 30,
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        BttColors.bgObsidian.withValues(alpha: 0.12),
                        BttColors.bgObsidian.withValues(alpha: 0.88),
                      ],
                      stops: const [0.2, 0.92],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 22,
                right: 22,
                bottom: 20,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const NoirEyebrow('Your music, kept on this phone'),
                    const SizedBox(height: 7),
                    Text('The salon is quiet.',
                        style: theme.displayMedium?.copyWith(fontSize: 30)),
                    const SizedBox(height: 8),
                    Text(
                      PlatformCopy.current.homeEmptyImportHint,
                      style: theme.bodyMedium?.copyWith(
                        color: BttColors.textPrimary.withValues(alpha: 0.8),
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: onImport,
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 13),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [
                              BttColors.goldBright,
                              BttColors.gold,
                              BttColors.goldDeep,
                            ]),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color:
                                    BttColors.goldDeep.withValues(alpha: 0.35),
                                blurRadius: 22,
                                offset: const Offset(0, 9),
                              ),
                            ],
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.add_circle_outline_rounded,
                                  size: 18, color: Color(0xFF2A1608)),
                              SizedBox(width: 8),
                              Text(
                                'Import your music',
                                style: TextStyle(
                                  color: Color(0xFF2A1608),
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
