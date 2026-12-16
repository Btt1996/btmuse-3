import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/btt_page_route.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/noir_salon.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/lyrics/lyrics_service.dart';
import 'package:btmu/features/lyrics/lyrics_view.dart';
import 'package:btmu/features/player/sharbon_cursor.dart';
import 'package:btmu/features/player/up_next_sheet.dart';
import 'package:btmu/features/smart_remix/smart_remix_screen.dart';

enum _PlayerTab { player, lyrics }

class FullScreenPlayer extends ConsumerStatefulWidget {
  const FullScreenPlayer({super.key});

  @override
  ConsumerState<FullScreenPlayer> createState() => _FullScreenPlayerState();
}

class _FullScreenPlayerState extends ConsumerState<FullScreenPlayer>
    with SingleTickerProviderStateMixin {
  _PlayerTab _tab = _PlayerTab.player;

  // Created once per player lifetime; no provider registration exists for
  // lyrics yet (app_providers.dart is untouched by this change). Wiring a
  // lyricsServiceProvider there is a one-line follow-up for the coordinator.
  final LyricsService _lyricsService = LyricsService();

  /// Spring for snap-back and fling-out. Damping ratio
  /// ζ = 28 / (2·√300) ≈ 0.81: slightly underdamped, so it settles fast
  /// with no visible bounce — iOS-sheet-like, not springy.
  static const SpringDescription _kDismissSpring = SpringDescription(
    mass: 1.0,
    stiffness: 300.0,
    damping: 28.0,
  );

  /// Dismiss when the sheet has travelled 25% of its height, or the
  /// downward release velocity exceeds 500 px/s (Item 2).
  static const double _kDismissFraction = 0.25;
  static const double _kDismissVelocity = 500.0;

  /// Drag fraction (of sheet height) at which the drag visuals saturate
  /// (artwork scale 0.94, sheet opacity 0.85, dim, radius, tilt). 0.35 puts
  /// full feedback just past the 0.25 dismiss threshold, so the gesture
  /// reads clearly before the point of no return.
  static const double _kDragVisualSaturation = 0.35;

  /// Entrance: artwork 0.92 → 1.0 + fade-in, 350 ms, easeOutCubic.
  late final AnimationController _entranceController;

  /// Dismiss drag: value 0..1 = drag offset as a fraction of sheet height.
  /// Driven directly by the gesture; animated only via [SpringSimulation]
  /// (animateWith), so fling duration is velocity-aware by construction.
  late final AnimationController _dragController;

  /// One listenable for the artwork builder (entrance + drag).
  late final Listenable _artworkAnimations;

  bool _isDismissing = false;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: BttMotion.entranceDuration,
    );
    // Duration is nominal: this controller is only ever driven with
    // animateWith(SpringSimulation), which ignores it.
    _dragController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _artworkAnimations =
        Listenable.merge([_entranceController, _dragController]);
    _entranceController.forward();
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _dragController.dispose();
    super.dispose();
  }

  double _sheetHeightOf(BuildContext context) =>
      MediaQuery.of(context).size.height * 0.94;

  // -- Dismiss gesture --------------------------------------------------------

  void _onDragStart(DragStartDetails details) {
    // A fresh drag wins over a spring-back still in flight.
    _dragController.stop();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final height = _sheetHeightOf(context);
    if (height <= 0) return;
    _dragController.value =
        (_dragController.value + details.delta.dy / height).clamp(0.0, 1.0);
  }

  void _onDragEnd(DragEndDetails details) {
    if (_isDismissing) return;
    final height = _sheetHeightOf(context);
    final offset = _dragController.value * height;
    final velocity = details.primaryVelocity ?? 0.0;
    if (offset > height * _kDismissFraction || velocity > _kDismissVelocity) {
      _flingOut(velocity / height);
    } else if (_dragController.value > 0.0 || velocity < 0.0) {
      _springBack(velocity / height);
    }
  }

  void _onDragCancel() {
    if (!_isDismissing && _dragController.value > 0.0) _springBack(0.0);
  }

  Future<void> _flingOut(double velocity) async {
    if (_isDismissing) return;
    _isDismissing = true;
    HapticFeedback.mediumImpact();
    final simulation = SpringSimulation(
      _kDismissSpring,
      _dragController.value,
      1.0,
      velocity.clamp(-4.0, 4.0),
    );
    try {
      await _dragController.animateWith(simulation);
    } catch (_) {
      // Controller disposed mid-flight (e.g. barrier-tap dismiss): ignore.
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _springBack(double velocity) async {
    final simulation = SpringSimulation(
      _kDismissSpring,
      _dragController.value,
      0.0,
      velocity.clamp(-4.0, 4.0),
    );
    try {
      await _dragController.animateWith(simulation);
    } catch (_) {
      // Disposed mid-flight: nothing to restore.
    }
  }

  /// Vertical-drag detector for the non-scrollable regions. The lyrics
  /// ListView is never wrapped in this: it must keep scrolling.
  Widget _buildDismissDetector({required Widget child}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: _onDragStart,
      onVerticalDragUpdate: _onDragUpdate,
      onVerticalDragEnd: _onDragEnd,
      onVerticalDragCancel: _onDragCancel,
      child: child,
    );
  }

  /// Hero flight shuttle: renders the artwork without any of the sheet's
  /// clipping, and morphs the corner radius 10 (mini) ↔ 26 (fullscreen)
  /// along the flight so the morph reads as one continuous shape change.
  static Widget _artworkFlightShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final hero = toHeroContext.widget as Hero;
    final radius = Tween<double>(
      begin: flightDirection == HeroFlightDirection.push ? 10.0 : 26.0,
      end: flightDirection == HeroFlightDirection.push ? 26.0 : 10.0,
    ).animate(animation);
    return AnimatedBuilder(
      animation: radius,
      builder: (context, child) => Material(
        type: MaterialType.transparency,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius.value),
          child: child,
        ),
      ),
      child: hero.child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final handler = ref.watch(audioHandlerProvider);
    final audioSettings = ref.watch(audioSettingsProvider);

    // The StreamBuilder subtree is passed as AnimatedBuilder.child so the
    // drag animation never rebuilds it — only the transform/opacity/dim
    // above it repaints each frame.
    return AnimatedBuilder(
      animation: _dragController,
      builder: (context, child) {
        final sheetHeight = _sheetHeightOf(context);
        final dragOffset = _dragController.value * sheetHeight;
        final dragProgress =
            (_dragController.value / _kDragVisualSaturation).clamp(0.0, 1.0);
        return SizedBox(
          height: sheetHeight,
          child: Stack(
            children: [
              // Drag-following dim: sits behind the sheet, so as the sheet
              // drops it darkens exactly the background being revealed.
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.45 * dragProgress),
                  ),
                ),
              ),
              Opacity(
                opacity: 1.0 - 0.15 * dragProgress,
                child: Transform.translate(
                  offset: Offset(0, dragOffset),
                  child: Container(
                    height: sheetHeight,
                    decoration: BoxDecoration(
                      color: BttColors.bgObsidian,
                      borderRadius: BorderRadius.vertical(
                        // Radius eases open (28 → 36) as the sheet detaches
                        // from the screen edges.
                        top: Radius.circular(28.0 + 8.0 * dragProgress),
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.vertical(
                        top: Radius.circular(28.0 + 8.0 * dragProgress),
                      ),
                      // 3.1: the gradient wash is gone. Flat matte ground;
                      // the BT gradient survives only as jewelry — the
                      // progress line Sharbon sits on.
                      child: SafeArea(
                        top: false,
                        child: child!,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
      child: StreamBuilder<Track?>(
        stream: handler.currentTrackStream,
        initialData: handler.currentTrack,
        builder: (context, trackSnap) {
          final track = trackSnap.data;
          if (track == null) {
            return const Center(child: Text('No track selected'));
          }

          return StreamBuilder<PlaybackState>(
            stream: handler.playbackState,
            builder: (context, stateSnap) {
              final state = stateSnap.data;
              final playing = state?.playing ?? false;
              final position = state?.updatePosition ?? Duration.zero;
              final totalSeconds = track.durationSeconds > 0
                  ? track.durationSeconds
                  : (handler.mediaItem.value?.duration?.inSeconds ?? 180);
              final maxMs =
                  (totalSeconds * 1000).toDouble().clamp(1000.0, 36000000.0);
              final currentMs =
                  position.inMilliseconds.toDouble().clamp(0.0, maxMs);

              // Noir Salon (3.2, mockup 03): the artwork's own colours
              // blurred into the room behind it, gold frame, serif title,
              // Sharbon on the gold line, machined gold disc, queue card.
              return Stack(
                fit: StackFit.expand,
                children: [
                  BttArtworkRoom(
                    artworkPath: track.artworkPath,
                    artworkUrl: track.artworkUrl,
                    seed: track.id,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 10, 22, 12),
                    child: Column(
                      children: [
                        _buildDismissDetector(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 44,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: BttColors.gold.withValues(alpha: 0.4),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  NoirIconButton(
                                    icon: Icons.keyboard_arrow_down_rounded,
                                    tooltip: 'Close player',
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const NoirEyebrow('Now playing'),
                                        if (handler.queueSourceLabel != null &&
                                            handler
                                                .queueSourceLabel!.isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Text(
                                              handler.queueSourceLabel!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium
                                                  ?.copyWith(fontSize: 12),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  // Everything the old footer carried that is
                                  // not Lyrics / Equaliser / Queue.
                                  PopupMenuButton<String>(
                                    tooltip: 'More',
                                    color: BttColors.bgElevated,
                                    icon: Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: BttColors.bgElevated
                                            .withValues(alpha: 0.55),
                                        border: Border.all(
                                            color: BttColors.borderStrong),
                                      ),
                                      child: Icon(Icons.more_horiz_rounded,
                                          color: BttColors.textPrimary,
                                          size: 19),
                                    ),
                                    onSelected: (value) {
                                      Navigator.of(context).push(
                                        BttPageRoute<void>(
                                          builder: (_) => value == 'boost'
                                              ? const AudioSettingsScreen()
                                              : const SmartRemixScreen(),
                                        ),
                                      );
                                    },
                                    itemBuilder: (_) => [
                                      PopupMenuItem(
                                        value: 'boost',
                                        child: Text(
                                            'Boost ${audioSettings.boostPercent}% & limiter'),
                                      ),
                                      const PopupMenuItem(
                                        value: 'remix',
                                        child: Text('Smart Remix'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (_tab == _PlayerTab.player) ...[
                          Expanded(
                            // Player tab is fully non-scrollable: the whole
                            // sheet is a dismiss zone here.
                            child: _buildDismissDetector(
                              child: Column(
                                children: [
                                  const Spacer(),
                                  _buildArtwork(track),
                                  const Spacer(),
                                  _buildTitle(context, track),
                                  const SizedBox(height: 8),
                                  _buildSeekSection(context, handler, position,
                                      maxMs, currentMs, playing),
                                  const SizedBox(height: 6),
                                  _buildTransportRow(handler, playing),
                                  const SizedBox(height: 12),
                                  _buildQueueCard(context, handler, state),
                                  const SizedBox(height: 10),
                                  _buildSalonButtons(context, handler),
                                  const SizedBox(height: 8),
                                  Text(
                                    'BTMUS BY TABOUBI AHMED',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          fontSize: 8,
                                          letterSpacing: 2.6,
                                          color: BttColors.textMuted,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ] else ...[
                          // Lyrics load lazily: LyricsView is only built (and
                          // only fetches) once this tab is opened.
                          // NOTE: the lyrics ListView is deliberately NOT wrapped
                          // in the dismiss detector — it must keep scrolling.
                          Expanded(
                            child: LyricsView(
                              track: track,
                              position: position,
                              duration: Duration(seconds: totalSeconds),
                              onSeek: (target) => handler.seek(target),
                              lyricsService: _lyricsService,
                              onClose: () =>
                                  setState(() => _tab = _PlayerTab.player),
                            ),
                          ),
                          _buildDismissDetector(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(height: 10),
                                _buildSeekSection(context, handler, position,
                                    maxMs, currentMs, playing),
                                const SizedBox(height: 6),
                                _buildTransportRow(handler, playing),
                                const SizedBox(height: 6),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  /// Artwork with the entrance (scale 0.92 → 1.0 + fade, 350 ms,
  /// easeOutCubic) and the drag feedback (scale → 0.94, restrained tilt and
  /// parallax lag) composed on one easing family so open, drag and dismiss
  /// feel like a single continuous motion.
  Widget _buildArtwork(Track track) {
    return AnimatedBuilder(
      animation: _artworkAnimations,
      builder: (context, child) {
        final easedEntrance =
            BttMotion.entranceCurve.transform(_entranceController.value);
        final entranceScale = 0.92 + 0.08 * easedEntrance;
        final dragProgress =
            (_dragController.value / _kDragVisualSaturation).clamp(0.0, 1.0);
        final dragScale = 1.0 - 0.06 * dragProgress;
        final dragOffset = _dragController.value * _sheetHeightOf(context);
        return Opacity(
          opacity: easedEntrance,
          child: Transform.scale(
            scale: entranceScale * dragScale,
            child: Transform.translate(
              // Parallax lag: the artwork trails the sheet by 6% of the
              // drag, so it feels weighted rather than glued on.
              offset: Offset(0, -dragOffset * 0.06),
              child: Transform.rotate(
                // Restrained tilt: 0.02 rad (~1.1°) at full drag.
                angle: 0.02 * dragProgress,
                child: child,
              ),
            ),
          ),
        );
      },
      child: Container(
        // The gold frame: machined gradient, deep coloured shadow.
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              BttColors.gold.withValues(alpha: 0.75),
              BttColors.goldDeep.withValues(alpha: 0.45),
              BttColors.plum,
              BttColors.goldDeep.withValues(alpha: 0.6),
            ],
          ),
          borderRadius: BorderRadius.circular(32),
          boxShadow: const [
            BoxShadow(
              color: Color(0x6607030E),
              blurRadius: 44,
              offset: Offset(0, 22),
            ),
          ],
        ),
        child: Hero(
          tag: 'artwork-${track.id}',
          flightShuttleBuilder: _artworkFlightShuttle,
          child: BttArtwork(
            artworkPath: track.artworkPath,
            artworkUrl: track.artworkUrl,
            seed: track.id,
            // As large as the sheet honestly allows beside the queue card.
            size: math
                .min(MediaQuery.of(context).size.width * 0.78,
                    _sheetHeightOf(context) * 0.335)
                .clamp(170.0, 340.0),
            radius: 26,
          ),
        ),
      ),
    );
  }

  /// Artist engraved, serif title, the heart in its glass circle.
  Widget _buildTitle(BuildContext context, Track track) {
    final theme = Theme.of(context).textTheme;
    final sub = [
      if (track.album.isNotEmpty && track.album != 'Single') track.album,
      if (track.format.isNotEmpty) track.format.toUpperCase(),
    ].join('  ·  ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              NoirEyebrow(track.artist),
              const SizedBox(height: 5),
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.displayMedium?.copyWith(fontSize: 32),
              ),
              if (sub.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.bodyMedium?.copyWith(fontSize: 12.5),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        NoirIconButton(
          icon: track.isFavorite
              ? Icons.favorite_rounded
              : Icons.favorite_border_rounded,
          tooltip: track.isFavorite ? 'Remove favourite' : 'Favourite',
          onPressed: () async {
            await ref
                .read(libraryRepositoryProvider)
                .toggleFavorite(track.id, !track.isFavorite);
            ref.invalidate(libraryTracksProvider);
          },
        ),
      ],
    );
  }

  /// Next in queue, honestly: the real next track when order is known
  /// (no shuffle), otherwise the queue's real size. Tapping opens Up Next.
  Widget _buildQueueCard(
      BuildContext context, BttAudioHandler handler, PlaybackState? state) {
    return StreamBuilder<List<Track>>(
      stream: handler.queueStream,
      initialData: handler.currentTracks,
      builder: (context, snap) {
        final queue = snap.data ?? handler.currentTracks;
        if (queue.length < 2) return const SizedBox.shrink();
        final index = state?.queueIndex ?? 0;
        Track? next;
        if (!handler.isShuffleEnabled) {
          if (index + 1 < queue.length) {
            next = queue[index + 1];
          } else if (handler.repeatMode == AudioServiceRepeatMode.all) {
            next = queue.first;
          }
        }
        final theme = Theme.of(context).textTheme;
        return Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => showUpNextSheet(context),
            borderRadius: BorderRadius.circular(20),
            child: Container(
              decoration: noirGlassDecoration(radius: 20),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: [
                  Icon(Icons.queue_music_rounded,
                      color: BttColors.gold, size: 20),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NoirEyebrow(
                            next != null ? 'Next in queue' : 'In queue'),
                        const SizedBox(height: 3),
                        Text(
                          next != null
                              ? [
                                  next.title,
                                  if (noirDuration(next.durationSeconds)
                                      .isNotEmpty)
                                    noirDuration(next.durationSeconds),
                                ].join('  ·  ')
                              : '${queue.length} tracks${handler.isShuffleEnabled ? '  ·  shuffle' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.titleMedium?.copyWith(fontSize: 14.5),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded,
                      color: BttColors.textMuted, size: 19),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Lyrics / Equaliser / Queue, as in the mockup. Equaliser is the audio
  /// settings screen (EQ, boost and limiter); Boost also sits in the
  /// header menu with its live percentage.
  Widget _buildSalonButtons(BuildContext context, BttAudioHandler handler) {
    Widget button(IconData icon, String label, VoidCallback onTap) {
      return Expanded(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            child: Container(
              height: 47,
              decoration: noirGlassDecoration(radius: 18, shadow: false),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: BttColors.gold, size: 17),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: BttColors.textPrimary,
                            fontSize: 12.5,
                          ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final queueLength = handler.currentTracks.length;
    return Row(
      children: [
        button(Icons.music_note_rounded, 'Lyrics',
            () => setState(() => _tab = _PlayerTab.lyrics)),
        const SizedBox(width: 10),
        button(Icons.tune_rounded, 'Equaliser', () {
          Navigator.of(context).push(
            BttPageRoute<void>(builder: (_) => const AudioSettingsScreen()),
          );
        }),
        const SizedBox(width: 10),
        button(
          Icons.queue_music_rounded,
          queueLength > 0 ? 'Queue · $queueLength' : 'Queue',
          () => showUpNextSheet(context),
        ),
      ],
    );
  }

  Widget _buildSeekSection(
    BuildContext context,
    BttAudioHandler handler,
    Duration position,
    double maxMs,
    double currentMs,
    bool playing,
  ) {
    // SliderThemeData has no gradient-track slot, so the gradient fill is
    // painted under a transparent-track Slider: the fill spans exactly the
    // thumb-travel range (inset by the 10 px thumb radius on each side).
    // Seek behavior is unchanged — the Slider still owns the gesture.
    // The thumb is Sharbon (v3.0.5, item 14); when nothing is playing he
    // paces along the track above the slider instead.
    final progress = maxMs > 0 ? (currentMs / maxMs).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        if (!playing) const SharbonIdleAnimation(),
        LayoutBuilder(
          builder: (context, constraints) {
            const thumbRadius = 10.0;
            final trackWidth = (constraints.maxWidth - thumbRadius * 2)
                .clamp(0.0, double.infinity);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: thumbRadius),
                  height: 4,
                  decoration: BoxDecoration(
                    color: BttColors.borderStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(left: thumbRadius),
                    width: trackWidth * progress,
                    height: 4,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [
                        BttColors.goldDeep,
                        BttColors.goldBright,
                        BttColors.gold,
                      ]),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: Colors.transparent,
                    inactiveTrackColor: Colors.transparent,
                    thumbShape: const SharbonThumbShape(),
                    overlayShape: SliderComponentShape.noOverlay,
                  ),
                  child: Slider(
                    value: currentMs,
                    min: 0.0,
                    max: maxMs,
                    onChanged: (v) =>
                        handler.seek(Duration(milliseconds: v.round())),
                  ),
                ),
              ],
            );
          },
        ),
        Row(
          children: [
            Text(
              _fmt(position),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: BttColors.gold,
                fontSize: 11.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: Text(
                playing ? 'SHARBON IS LISTENING' : '',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 8.5,
                      letterSpacing: 2.4,
                      color: BttColors.textMuted,
                    ),
              ),
            ),
            Text(
              '-${_fmt(Duration(milliseconds: (maxMs - currentMs).round().clamp(0, 36000000)))}',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 11.5,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTransportRow(BttAudioHandler handler, bool playing) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          icon: Icon(
            Icons.shuffle_rounded,
            color:
                handler.isShuffleEnabled ? BttColors.gold : BttColors.textMuted,
          ),
          onPressed: () => handler.setShuffleMode(
            handler.isShuffleEnabled
                ? AudioServiceShuffleMode.none
                : AudioServiceShuffleMode.all,
          ),
        ),
        IconButton(
          icon: const Icon(Icons.skip_previous_rounded, size: 38),
          onPressed: () {
            HapticFeedback.lightImpact();
            handler.skipToPrevious();
          },
        ),
        // The machined gold disc (mockup 03).
        GoldDisc(
          size: 76,
          icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tooltip: playing ? 'Pause' : 'Play',
          onTap: () {
            HapticFeedback.lightImpact();
            if (playing) {
              handler.pause();
            } else {
              handler.play();
            }
          },
        ),
        IconButton(
          icon: const Icon(Icons.skip_next_rounded, size: 38),
          onPressed: () {
            HapticFeedback.lightImpact();
            handler.skipToNext();
          },
        ),
        IconButton(
          icon: Icon(
            handler.repeatMode == AudioServiceRepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            color: handler.repeatMode == AudioServiceRepeatMode.none
                ? BttColors.textMuted
                : BttColors.gold,
          ),
          onPressed: () {
            final next = switch (handler.repeatMode) {
              AudioServiceRepeatMode.none => AudioServiceRepeatMode.all,
              AudioServiceRepeatMode.all => AudioServiceRepeatMode.one,
              _ => AudioServiceRepeatMode.none,
            };
            handler.setRepeatMode(next);
          },
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}
