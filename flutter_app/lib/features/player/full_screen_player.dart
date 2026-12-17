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
import 'package:btmu/app/widgets/bt_sea_widgets.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/features/audio_settings/audio_settings_screen.dart';
import 'package:btmu/features/lyrics/lyrics_service.dart';
import 'package:btmu/features/lyrics/lyrics_view.dart';
import 'package:btmu/features/player/up_next_sheet.dart';
import 'package:btmu/features/scan_data/scan_data_sheet.dart';
import 'package:btmu/features/smart_remix/smart_remix_screen.dart';

enum _PlayerTab { player, lyrics }

class FullScreenPlayer extends ConsumerStatefulWidget {
  const FullScreenPlayer({super.key});

  @override
  ConsumerState<FullScreenPlayer> createState() => _FullScreenPlayerState();
}

class _FullScreenPlayerState extends ConsumerState<FullScreenPlayer>
    with TickerProviderStateMixin {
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

  bool _spritesPrecached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_spritesPrecached) return;
    _spritesPrecached = true;
    // Sharbon's sprites, decoded before they are first needed so the
    // rest/sleep swap and the walk cycle never pop in late.
    for (final asset in [
      'assets/sharbon/cat-rest.png',
      'assets/sharbon/cat-sleep.png',
      for (var i = 1; i <= 12; i++) 'assets/sharbon/cat-walk-$i.png',
    ]) {
      precacheImage(AssetImage(asset), context);
    }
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

  /// Hero flight shuttle: the island flies unclipped, so the blob
  /// outline itself grows from the mini-player thumb to the player
  /// cover with no rectangular mask cutting its corners.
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

              // Design v2 (03/04): the song's liquids in the sea
              // behind a huge island cover, big btsansfont title,
              // scan pill, blue-to-terracotta stream with Sharbon
              // walking it, ivory disc between glass prev/next.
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
                                  color: BttColors.textPrimary
                                      .withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  BtIconButton(
                                    icon: Icons.keyboard_arrow_down_rounded,
                                    tooltip: 'Close player',
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                  ),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const BtEyebrow('Now playing'),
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
                                  Expanded(
                                    child: Center(
                                        child: _buildArtwork(track, playing)),
                                  ),
                                  _buildTitle(context, track, playing),
                                  const SizedBox(height: 10),
                                  Align(
                                    alignment: Alignment.centerRight,
                                    child: _buildScanPill(context, track),
                                  ),
                                  const SizedBox(height: 4),
                                  _buildSeekSection(context, handler, position,
                                      maxMs, currentMs, playing),
                                  const SizedBox(height: 4),
                                  _buildTransportRow(handler, playing),
                                  const SizedBox(height: 10),
                                  _buildQueueCard(context, handler, state),
                                  const SizedBox(height: 8),
                                  _buildSalonButtons(context, handler),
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

  /// The huge liquid island (v2 03/04), centred, with the entrance
  /// (scale 0.92 → 1.0 + fade, 350 ms, easeOutCubic) and the drag
  /// feedback (scale → 0.94, restrained tilt and parallax lag)
  /// composed on one easing family so open, drag and dismiss feel
  /// like a single continuous motion. Playing, Sharbon rests at the
  /// island's lower-right edge; paused, he sleeps small on an ivory
  /// moon overlapping that edge — never a giant disc.
  Widget _buildArtwork(Track track, bool playing) {
    // As huge as the sheet honestly allows: the fixed rows under
    // the island (title, scan pill, stream, transport, queue,
    // salon buttons) take ~478 px, and the island may bleed ~56 px
    // into the gaps around its slot, never over the title/header.
    final slot = _sheetHeightOf(context) - 478;
    final size = math
        .min(MediaQuery.of(context).size.width * 0.82, slot + 56)
        .clamp(168.0, 330.0);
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
              // Parallax lag: the island trails the sheet by 6% of the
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
      child: SizedBox(
        width: size * 1.10,
        height: size * 0.94,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Hero(
              tag: 'artwork-${track.id}',
              flightShuttleBuilder: _artworkFlightShuttle,
              child: Transform.scale(
                scaleX: 1.10,
                scaleY: 0.94,
                child: BttArtwork(
                  artworkPath: track.artworkPath,
                  artworkUrl: track.artworkUrl,
                  seed: track.id,
                  size: size,
                  shadow: true,
                ),
              ),
            ),
            Positioned(
              right: -size * 0.07,
              bottom: -size * 0.05,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale:
                        Tween<double>(begin: 0.92, end: 1).animate(animation),
                    child: child,
                  ),
                ),
                child: playing
                    ? _sharbonSprite('assets/sharbon/cat-rest.png', size * 0.40,
                        key: const ValueKey('rest'))
                    : _sleepingMoon(size, key: const ValueKey('sleep')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A Sharbon sprite from the v2 asset set. If the asset ever fails
  /// to load the island simply stands alone — no broken-image box.
  Widget _sharbonSprite(String asset, double width,
      {Key? key, bool glow = false}) {
    final sprite = Image.asset(
      asset,
      width: width,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => SizedBox(width: width),
    );
    if (!glow) return KeyedSubtree(key: key, child: sprite);
    // A breath of sea-light behind the black cat, so his silhouette
    // reads against the dark room the way it does in v2.
    return KeyedSubtree(
      key: key,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: width * 1.05,
            height: width * 0.72,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF57B6D9).withValues(alpha: 0.30),
                  const Color(0xFF57B6D9).withValues(alpha: 0),
                ],
              ),
            ),
          ),
          sprite,
        ],
      ),
    );
  }

  /// Paused (v2 04): an ivory moon at the island's edge with Sharbon
  /// asleep across it, small against the cover.
  Widget _sleepingMoon(double islandSize, {Key? key}) {
    final moon = islandSize * 0.27;
    return SizedBox(
      key: key,
      width: islandSize * 0.38,
      height: moon * 1.06,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          Container(
            width: moon,
            height: moon,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const RadialGradient(
                center: Alignment(-0.35, -0.4),
                radius: 1.05,
                colors: [
                  Color(0xFFFFFDF6),
                  Color(0xFFE5E1D6),
                  Color(0xFFB9B2A2),
                ],
                stops: [0, 0.62, 1],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFAF9F5).withValues(alpha: 0.35),
                  blurRadius: 34,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
          Positioned(
            bottom: moon * 0.16,
            child: _sharbonSprite(
                'assets/sharbon/cat-sleep.png', islandSize * 0.44),
          ),
        ],
      ),
    );
  }

  /// Big btsansfont title on the left, artist muted under it
  /// (v2: "Terracotta Sky / Desert Lines · Liquid Sessions"), the
  /// heart kept as a glass circle on the right. Paused, the sub-line
  /// says so the v2 way: "… · Sharbon is sleeping".
  Widget _buildTitle(BuildContext context, Track track, bool playing) {
    final theme = Theme.of(context).textTheme;
    final sub = [
      track.artist,
      if (track.album.isNotEmpty && track.album != 'Single') track.album,
      if (!playing) 'Sharbon is sleeping',
    ].join('  ·  ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                track.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.displayMedium?.copyWith(
                  fontFamily: 'btsansfont',
                  fontSize: 34,
                  fontWeight: FontWeight.w700,
                  height: 1.05,
                  color: BttColors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            BtIconButton(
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
        ),
        const SizedBox(height: 5),
        // Full width, so "… · Sharbon is sleeping" never truncates
        // against the heart.
        Text(
          sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.bodyMedium?.copyWith(
            fontSize: 14,
            color: BttColors.textPrimary.withValues(alpha: 0.82),
          ),
        ),
      ],
    );
  }

  /// The v2 glass pill, right-aligned above the stream. It opens the
  /// song's real data — read from the track on this phone, nothing
  /// invented and nothing sent anywhere.
  Widget _buildScanPill(BuildContext context, Track track) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => showScanDataSheet(context, ref, track),
        onLongPress: () => _showSongData(context, track),
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                BttColors.textPrimary.withValues(alpha: 0.11),
                BttColors.textPrimary.withValues(alpha: 0.035),
              ],
            ),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
                color: BttColors.textPrimary.withValues(alpha: 0.16)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.gps_fixed_rounded,
                  size: 14, color: BttColors.textPrimary),
              const SizedBox(width: 7),
              Text(
                'Scan data of song',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: BttColors.textPrimary,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showSongData(BuildContext context, Track track) {
    final rows = <(String, String)>[
      ('Title', track.title),
      ('Artist', track.artist),
      if (track.album.isNotEmpty) ('Album', track.album),
      if (track.genre != null && track.genre!.isNotEmpty)
        ('Genre', track.genre!),
      if (track.format.isNotEmpty) ('Format', track.format.toUpperCase()),
      if (track.durationSeconds > 0)
        ('Duration', _fmt(Duration(seconds: track.durationSeconds))),
      if (track.fileSizeBytes > 0)
        (
          'File size',
          '${(track.fileSizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        ),
      if (track.bpm != null)
        (
          'Tempo',
          '${track.bpm!.round()} BPM'
              '${track.isAnalysisEstimated ? ' (estimated)' : ''}'
        ),
      if (track.energyScore != null)
        (
          'Energy',
          '${(track.energyScore! * 100).round()}%'
              '${track.isAnalysisEstimated ? ' (estimated)' : ''}'
        ),
      ('Plays', '${track.playCount}'),
      if (track.sourceProvider.isNotEmpty) ('Source', track.sourceProvider),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
        decoration: btGlassDecoration(radius: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Song data',
              style: Theme.of(sheetContext).textTheme.titleLarge?.copyWith(
                    fontFamily: 'btsansfont',
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 3),
            Text(
              'Read from this song on your phone.',
              style: Theme.of(sheetContext).textTheme.bodyMedium?.copyWith(
                    fontSize: 12.5,
                    color: BttColors.textPrimary.withValues(alpha: 0.82),
                  ),
            ),
            const SizedBox(height: 14),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 92,
                      child: Text(
                        label,
                        style: Theme.of(sheetContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(
                              fontSize: 12.5,
                              color:
                                  BttColors.textPrimary.withValues(alpha: 0.55),
                            ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value,
                        style: Theme.of(sheetContext)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(
                              fontSize: 13.5,
                              color: BttColors.textPrimary,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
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
              decoration: btGlassDecoration(radius: 20),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              child: Row(
                children: [
                  const Icon(Icons.queue_music_rounded,
                      color: Color(0xFF57B6D9), size: 20),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        BtEyebrow(next != null ? 'Next in queue' : 'In queue'),
                        const SizedBox(height: 3),
                        Text(
                          next != null
                              ? [
                                  next.title,
                                  if (seaDuration(next.durationSeconds)
                                      .isNotEmpty)
                                    seaDuration(next.durationSeconds),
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

  /// Lyrics / Equaliser / Queue, kept under the transport. Equaliser is the audio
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
              decoration: btGlassDecoration(radius: 18, shadow: false),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: const Color(0xFFE0704F), size: 17),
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
    // The v2 stream: a blue-to-terracotta fill with a soft glow,
    // Sharbon walking along it while the song plays. SliderThemeData
    // has no gradient-track slot, so the fill is painted under a
    // transparent-track Slider spanning exactly the thumb-travel
    // range; the Slider still owns the seek gesture, and its thumb
    // is a small ivory droplet under Sharbon's feet.
    final progress = maxMs > 0 ? (currentMs / maxMs).clamp(0.0, 1.0) : 0.0;
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            const thumbRadius = 10.0;
            final trackWidth = (constraints.maxWidth - thumbRadius * 2)
                .clamp(0.0, double.infinity);
            final catX = (thumbRadius + trackWidth * progress - 23).clamp(
                0.0, (constraints.maxWidth - 46).clamp(0.0, double.infinity));
            return SizedBox(
              height: 52,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: thumbRadius,
                    right: thumbRadius,
                    bottom: 13,
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: BttColors.textPrimary.withValues(alpha: 0.17),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  Positioned(
                    left: thumbRadius,
                    bottom: 13,
                    child: Container(
                      width: trackWidth * progress,
                      height: 6,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [
                            Color(0xFF1282AF),
                            Color(0xFF57B6D9),
                            Color(0xFFE0704F),
                          ],
                          stops: [0, 0.45, 1],
                        ),
                        borderRadius: BorderRadius.circular(3),
                        boxShadow: [
                          BoxShadow(
                            color:
                                const Color(0xFF57B6D9).withValues(alpha: 0.55),
                            blurRadius: 14,
                          ),
                          BoxShadow(
                            color:
                                const Color(0xFFE0704F).withValues(alpha: 0.35),
                            blurRadius: 22,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (playing)
                    Positioned(
                      left: catX,
                      bottom: 15,
                      child: const _WalkingSharbon(width: 54),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: Colors.transparent,
                        inactiveTrackColor: Colors.transparent,
                        thumbShape: const _StreamDropletThumb(),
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
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Text(
              _fmt(position),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 12,
                color: BttColors.textPrimary.withValues(alpha: 0.66),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            Text(
              _fmt(Duration(milliseconds: maxMs.round())),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontSize: 12,
                color: BttColors.textPrimary.withValues(alpha: 0.66),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Glass prev/next, the big ivory play/pause disc between them
  /// (v2 03/04), shuffle and repeat kept as quiet glass circles at
  /// the ends so no control is lost to the redesign.
  Widget _buildTransportRow(BttAudioHandler handler, bool playing) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _GlassTransportButton(
          size: 44,
          icon: Icons.shuffle_rounded,
          iconSize: 19,
          tooltip: 'Shuffle',
          active: handler.isShuffleEnabled,
          onTap: () => handler.setShuffleMode(
            handler.isShuffleEnabled
                ? AudioServiceShuffleMode.none
                : AudioServiceShuffleMode.all,
          ),
        ),
        const SizedBox(width: 10),
        _GlassTransportButton(
          size: 54,
          icon: Icons.skip_previous_rounded,
          iconSize: 26,
          tooltip: 'Previous',
          onTap: () {
            HapticFeedback.lightImpact();
            handler.skipToPrevious();
          },
        ),
        const SizedBox(width: 18),
        BtDisc(
          size: 82,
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
        const SizedBox(width: 18),
        _GlassTransportButton(
          size: 54,
          icon: Icons.skip_next_rounded,
          iconSize: 26,
          tooltip: 'Next',
          onTap: () {
            HapticFeedback.lightImpact();
            handler.skipToNext();
          },
        ),
        const SizedBox(width: 10),
        _GlassTransportButton(
          size: 44,
          icon: handler.repeatMode == AudioServiceRepeatMode.one
              ? Icons.repeat_one_rounded
              : Icons.repeat_rounded,
          iconSize: 19,
          tooltip: 'Repeat',
          active: handler.repeatMode != AudioServiceRepeatMode.none,
          onTap: () {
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

/// A glass circle transport button (v2 prev/next). [active] tints the
/// icon terracotta and warms the glass, for shuffle/repeat state.
class _GlassTransportButton extends StatelessWidget {
  final double size;
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  const _GlassTransportButton({
    required this.size,
    required this.icon,
    required this.iconSize,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  BttColors.textPrimary.withValues(alpha: 0.11),
                  BttColors.textPrimary.withValues(alpha: 0.035),
                ],
              ),
              border: Border.all(
                color: active
                    ? const Color(0xFFE0704F).withValues(alpha: 0.65)
                    : BttColors.textPrimary.withValues(alpha: 0.16),
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x59000000),
                  blurRadius: 24,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Icon(
              icon,
              size: iconSize,
              color: active ? const Color(0xFFE0704F) : BttColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// The stream's thumb: a small ivory droplet at Sharbon's feet, so
/// the seek point stays visible under the walking cat.
class _StreamDropletThumb extends SliderComponentShape {
  const _StreamDropletThumb();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size(20, 20);

  @override
  void paint(
    PaintingContext context,
    Offset thumbCenter, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(
      thumbCenter,
      9,
      Paint()..color = Colors.white.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      thumbCenter,
      4.5,
      Paint()..color = const Color(0xFFFAF9F5),
    );
  }
}

/// Sharbon walking the stream: the twelve v2 walk sprites cycled
/// while the song plays. One small ticker, repaint-isolated; the
/// widget only exists in the playing state.
class _WalkingSharbon extends StatefulWidget {
  final double width;
  const _WalkingSharbon({required this.width});

  @override
  State<_WalkingSharbon> createState() => _WalkingSharbonState();
}

class _WalkingSharbonState extends State<_WalkingSharbon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 840),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final frame = (_controller.value * 12).floor() % 12 + 1;
          return Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: widget.width * 1.1,
                height: widget.width * 0.8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      const Color(0xFF57B6D9).withValues(alpha: 0.32),
                      const Color(0xFF57B6D9).withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
              Image.asset(
                'assets/sharbon/cat-walk-$frame.png',
                width: widget.width,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => SizedBox(width: widget.width),
              ),
            ],
          );
        },
      ),
    );
  }
}
