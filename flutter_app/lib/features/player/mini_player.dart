import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/bt_controls_family.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/player/full_screen_player.dart';
import 'package:btmu/features/player/sharbon_cursor.dart';

/// Playback progress 0..1, one calculation for the mini-player strip
/// and the folding bar's circle arc (3.1) — same duration fallback as
/// the fullscreen player, so the two never disagree.
double btmusPlaybackProgress({
  required Track track,
  required PlaybackState? state,
  Duration? mediaDuration,
}) {
  final position = state?.updatePosition ?? Duration.zero;
  final totalSeconds = track.durationSeconds > 0
      ? track.durationSeconds
      : (mediaDuration?.inSeconds ?? 180);
  final maxMs = (totalSeconds * 1000).toDouble().clamp(1000.0, 36000000.0);
  return position.inMilliseconds.toDouble().clamp(0.0, maxMs) / maxMs;
}

class MiniPlayer extends ConsumerWidget {
  /// Shell hooks (3.1): hold the folding bar open while the player sheet
  /// is up, so the Hero artwork lands on a visible mini-player. Null on
  /// pushed routes, where there is no folding bar.
  final VoidCallback? onPlayerOpened;
  final VoidCallback? onPlayerClosed;

  const MiniPlayer({super.key, this.onPlayerOpened, this.onPlayerClosed});

  /// Same flight shuttle as FullScreenPlayer: the island flies
  /// unclipped, so the blob outline itself grows from thumb to
  /// player cover with no rectangular mask cutting its corners.
  static Widget _artworkFlightShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final hero = toHeroContext.widget as Hero;
    return Material(type: MaterialType.transparency, child: hero.child);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);

    return StreamBuilder<Track?>(
      stream: handler.currentTrackStream,
      initialData: handler.currentTrack,
      builder: (context, trackSnap) {
        final track = trackSnap.data;
        if (track == null) return const SizedBox.shrink();

        return StreamBuilder<PlaybackState>(
          stream: handler.playbackState,
          builder: (context, stateSnap) {
            final state = stateSnap.data;
            final playing = state?.playing ?? false;
            final progress = btmusPlaybackProgress(
              track: track,
              state: state,
              mediaDuration: handler.mediaItem.value?.duration,
            );

            return Dismissible(
              key: ValueKey('mini-player-${track.id}'),
              direction: DismissDirection.horizontal,
              dismissThresholds: const {
                DismissDirection.startToEnd: 0.45,
                DismissDirection.endToStart: 0.45,
              },
              onDismissed: (_) {
                HapticFeedback.mediumImpact();
                handler.stopAndClear();
              },
              child: GestureDetector(
              onTap: () {
                onPlayerOpened?.call();
                showModalBottomSheet<void>(
                  context: context,
                  routeSettings:
                      const RouteSettings(name: 'bt-fullscreen-player'),
                  isScrollControlled: true,
                  useSafeArea: false,
                  constraints: const BoxConstraints(maxHeight: double.infinity),
                  backgroundColor: Colors.transparent,
                  // The fullscreen player owns the dismiss gesture itself
                  // (spring snap-back / fling-out); the sheet's native drag
                  // must not double-handle it.
                  enableDrag: false,
                  builder: (_) => const FullScreenPlayer(),
                ).whenComplete(() => onPlayerClosed?.call());
              },
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                // Nearly opaque (U5): card text must not show through.
                decoration: btGlassDecoration(radius: 28).copyWith(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xF7052138),
                      Color(0xFA082A45),
                      Color(0xF26D172A),
                    ],
                  ),
                  border: Border.all(
                      color: BtFlowColors.beige.withValues(alpha: 0.45)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Hero(
                          tag: 'artwork-${track.id}',
                          flightShuttleBuilder: _artworkFlightShuttle,
                          child: BttArtwork(
                            artworkPath: track.artworkPath,
                            artworkUrl: track.artworkUrl,
                            seed: track.id,
                            size: 54,
                            radius: 18,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w700),
                              ),
                              Text(
                                track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(fontSize: 12.5),
                              ),
                            ],
                          ),
                        ),
                        // Item 9 oil, mini size: play is the oil
                        // bubble (keeps animation in low-resources,
                        // item 16); next is blue+red oil, static —
                        // the mini-player is always on screen, so it
                        // must not burn frames (item 11 perf).
                        BtOilButton(
                          spec: BtOilSpec.bubble,
                          shape: BtOilShape.bubble,
                          size: 46,
                          playing: playing,
                          absorbShock: playing,
                          freezeInLow: false,
                          semanticLabel: playing ? 'Pause' : 'Play',
                          onTap: () {
                            HapticFeedback.lightImpact();
                            if (playing) {
                              handler.pause();
                            } else {
                              handler.play();
                            }
                          },
                          child: Icon(
                            playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 22,
                            color: const Color(0xFFFAF9F5),
                          ),
                        ),
                        const SizedBox(width: 4),
                        BtOilButton(
                          spec: BtOilSpec.next,
                          size: 44,
                          animated: false,
                          semanticLabel: 'Next',
                          onTap: () {
                            HapticFeedback.lightImpact();
                            handler.skipToNext();
                          },
                          child: const Icon(
                            Icons.skip_next_rounded,
                            size: 24,
                            color: Color(0xFFFAF9F5),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // Progress bar with Sharbon (v3.0.5, item 14) sitting
                    // at its leading edge. The cat is 14 px and rides
                    // just above the 3 px bar, so the bar itself is
                    // unchanged.
                    SizedBox(
                      width: double.infinity,
                      height: 17,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final width = constraints.maxWidth;
                          final catX = (progress * width - 7).clamp(
                            0.0,
                            (width - 14).clamp(0.0, double.infinity),
                          );
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(2),
                                  child: Stack(
                                    children: [
                                      Container(
                                          height: 4,
                                          color: BttColors.borderStrong),
                                      FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: progress,
                                        child: Container(
                                          height: 4,
                                          decoration: const BoxDecoration(
                                            // Seek law: blue heating
                                            // to red along the song.
                                            gradient: LinearGradient(colors: [
                                              BtFlowColors.blueCurrentBright,
                                              BtFlowColors.blueBase,
                                              BtFlowColors.crimsonBright,
                                            ]),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Positioned(
                                left: catX,
                                top: 0,
                                child: SharbonCursor(
                                  size: 14,
                                  outlineColor: BtFlowColors.ivory
                                      .withValues(alpha: 0.30),
                                  eyeColor: BtFlowColors.ivory,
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
              ),
            );
          },
        );
      },
    );
  }
}
