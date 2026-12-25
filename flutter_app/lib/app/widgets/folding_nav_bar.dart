// Btmus 3.2 — the folding lower bar, deterministic (audit Variant A).
//
// Ahmed's rule, made exact: scrolling shows the full floating pill;
// the pill folds into one droplet circle exactly 500 ms after the LAST
// scroll update; tapping the circle
// brings the bar back and it stays until the next scroll stops.
//
// Why 3.1 felt random, and what is gone: "stopped" was physics settle +
// 900 ms (a fling folded seconds after a drag), a hidden 4 s timer ran
// after taps, 1 px jiggles and overscroll re-expanded, and a missed
// scroll-end could wedge the state. Now:
// - ONE timer. Every qualifying [ScrollUpdateNotification] retriggers it,
//   so momentum, bounce and drag all fold 500 ms after motion visibly
//   stops. Scroll-end itself schedules nothing.
// - A gesture counts only after >8 px accumulated movement. A jiggle
//   neither expands the circle nor arms a fold.
// - Overscroll never flips the state (it is not movement of the list).
// - Tap-expand and tab choice arm no timer and cancel any pending fold.
// - Initial state EXPANDED. Watchdog: a scroll that starts and says
//   nothing for 1.5 s is treated as ended, without folding; a missed
//   scroll-end after real movement still folds on the 500 ms timer.
// - Reduced motion: identical state machine, zero travel.
// - Haptic on tap-expand only (in the shell), never on scroll or fold.
//
// This file holds the pure state machine ([FoldingBarController], timer
// injectable) and the presentational [FoldingNavBar]. The shell owns the
// one AnimationController so the mini-player and the bar move together.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/core/services/btt_audio_handler.dart';

/// Schedules [callback] after [delay] and returns its cancel function.
/// Injectable so the state machine is testable without real timers.
typedef FoldingBarSchedule = void Function() Function(
  Duration delay,
  void Function() callback,
);

void Function() _timerSchedule(Duration delay, void Function() callback) {
  final timer = Timer(delay, callback);
  return timer.cancel;
}

/// Pure fold/expand state machine. [expanded] is the target state; the
/// shell animates towards it whenever this notifies.
class FoldingBarController extends ChangeNotifier {
  FoldingBarController({
    FoldingBarSchedule schedule = _timerSchedule,
    bool reducedMotion = false,
  })  : _schedule = schedule,
        _reducedMotion = reducedMotion;

  final FoldingBarSchedule _schedule;

  bool _expanded = true;
  bool _scrolling = false;
  bool _reducedMotion;
  double _accumulated = 0;
  bool _qualified = false;
  void Function()? _cancelTimer;
  bool _disposed = false;

  /// Target state: true = full pill, false = circle.
  bool get expanded => _expanded;

  bool get scrolling => _scrolling;

  bool get reducedMotion => _reducedMotion;

  set reducedMotion(bool value) {
    if (_reducedMotion == value) return;
    _reducedMotion = value;
    // Notify so the shell can snap a travel already in flight.
    notifyListeners();
  }

  /// Travel time for the current target; zero under reduced motion.
  Duration get travelDuration => _reducedMotion
      ? Duration.zero
      : (_expanded ? BttMotion.expandDuration : BttMotion.foldDuration);

  /// A primary vertical scroll began. Bookkeeping always resets (the
  /// watchdog half of the missed-scroll-end guard), any fold pending from
  /// the previous gesture is cancelled, and the watchdog is armed in case
  /// this scroll never says another word. Nothing expands yet: touching
  /// the list is not scrolling it.
  void onScrollStart() {
    _scrolling = true;
    _accumulated = 0;
    _qualified = false;
    _arm(BttMotion.foldWatchdogDelay, fold: false);
  }

  /// The list moved [delta] px (drag or momentum — deliberately the same).
  /// Past the 8 px threshold the pill shows and the one timer is
  /// retriggered, so the fold lands exactly 500 ms after the last update.
  void onScrollUpdate(double delta) {
    if (!_scrolling) onScrollStart(); // an update whose start was missed
    _accumulated += delta.abs();
    if (!_qualified && _accumulated <= BttMotion.foldScrollThreshold) {
      return; // a jiggle: no expand, no fold armed
    }
    _qualified = true;
    _setExpanded(true);
    _arm(BttMotion.foldIdleDelay, fold: true);
  }

  /// The scroll ended. Schedules nothing: a qualifying scroll already
  /// armed the 500 ms timer on its last update, and that timing must not
  /// move. An unqualified gesture just drops its watchdog.
  void onScrollEnd() {
    _scrolling = false;
    if (!_qualified) _cancel();
    _accumulated = 0;
    _qualified = false;
  }

  /// The circle was tapped: the pill returns and STAYS until the next
  /// scroll stops. No auto-fold, ever.
  void expandByTap() {
    _cancel();
    _scrolling = false;
    _accumulated = 0;
    _qualified = false;
    _setExpanded(true);
  }

  /// A tab was chosen: no timer. A fold still pending from the scroll
  /// that brought the bar up is cancelled — the user is using the bar.
  void onTabSelected() {
    _cancel();
    _setExpanded(true);
  }

  /// Hold the pill (and the mini-player above it) open with nothing
  /// pending — used while the full player sheet is up, so its Hero
  /// artwork always lands back on a visible mini-player.
  void holdExpanded() {
    _cancel();
    _setExpanded(true);
  }

  void _arm(Duration delay, {required bool fold}) {
    _cancel();
    _cancelTimer = _schedule(delay, () {
      _cancelTimer = null;
      if (_disposed) return;
      _scrolling = false;
      _accumulated = 0;
      _qualified = false;
      if (fold) _setExpanded(false);
    });
  }

  void _cancel() {
    _cancelTimer?.call();
    _cancelTimer = null;
  }

  void _setExpanded(bool value) {
    if (_expanded == value) return;
    _expanded = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel();
    super.dispose();
  }
}

/// Feed a scroll notification to [controller]. Only the primary vertical
/// scroll counts: horizontal rows (recently played, library chips) and
/// nested scrollables are filtered by axis and depth, and overscroll is
/// ignored outright — tugging an edge never flips the bar. Always returns
/// false; the notification keeps bubbling.
bool handleFoldingBarScroll(
  FoldingBarController controller,
  ScrollNotification notification,
) {
  if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
    return false;
  }
  if (notification is ScrollStartNotification) {
    controller.onScrollStart();
  } else if (notification is ScrollUpdateNotification) {
    controller.onScrollUpdate(notification.scrollDelta ?? 0);
  } else if (notification is ScrollEndNotification) {
    controller.onScrollEnd();
  }
  // OverscrollNotification / UserScrollNotification: deliberately nothing.
  return false;
}

/// One destination in the bar, in pill order.
class FoldingNavDestination {
  final int tabIndex;
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  /// Item 12: this tab's own colour identity — the sliding pill
  /// takes it (and changes colour) when the tab is selected.
  final Color identity;

  const FoldingNavDestination({
    required this.tabIndex,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.identity = const Color(0xFF0E5478),
  });
}

/// The bar itself, driven by [expansion] (1 = full pill, 0 = droplet).
///
/// Design v2 (screens.html `.bar` / `.droplet`): a 66 px glass pill —
/// white .11→.035 gradient, 1 px white .16 border, deep shadow — with
/// the sea waves painted behind the icons inside the pill, the
/// destinations split around a centre 44 px terracotta play disc, and
/// the selected glyph lit white with a blue glow. Folded it is the
/// 96 px droplet: radial blue glass, three glyphs inside (library /
/// play / import in v2 order), the playback arc just outside, and a
/// tap anywhere restores the pill. Sharbon's catch is the overlay's
/// job, not the bar's. Gradient glass only, no BackdropFilter: a live
/// blur over a scrolling list is the one cost a low-end phone should
/// not pay for chrome.
///
/// The centre disc is real playback, not decoration: [onPlayTap] /
/// [isPlaying] when the shell passes them, otherwise the disc reads
/// `audioHandlerProvider` itself (play/pause toggle, live icon). With
/// no ProviderScope (widget tests) it degrades to a plain disc.
class FoldingNavBar extends StatefulWidget {
  final double expansion;
  final int selectedIndex;
  final List<FoldingNavDestination> destinations;
  final ValueChanged<int> onSelected;
  final VoidCallback onExpandTap;

  /// 0..1 playback progress, or null when no track is loaded.
  final double? playbackProgress;

  /// Optional shell-wired centre-disc action/state. Null = self-wire
  /// through `audioHandlerProvider`.
  final VoidCallback? onPlayTap;
  final bool? isPlaying;

  const FoldingNavBar({
    super.key,
    required this.expansion,
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
    required this.onExpandTap,
    this.playbackProgress,
    this.onPlayTap,
    this.isPlaying,
  });

  /// Item 12: the ignored bar becomes a beautiful oil circle of
  /// proper size (~64dp, not the old huge droplet).
  static const double circleSize = 64;
  static const double pillHeight = 66;

  @override
  State<FoldingNavBar> createState() => _FoldingNavBarState();
}

class _FoldingNavBarState extends State<FoldingNavBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _oil = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_syncOil);
  }

  @override
  void didUpdateWidget(FoldingNavBar old) {
    super.didUpdateWidget(old);
    _syncOil();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_syncOil);
    _oil.dispose();
    super.dispose();
  }

  /// Oil drifts only while folded, never in light-on-resources mode
  /// (item 16) or under reduced motion — zero cost when expanded.
  void _syncOil() {
    final run =
        widget.expansion < 0.99 && !BtResourceMode.low.value && !_reduceMotion;
    if (run && !_oil.isAnimating) {
      _oil.repeat();
    } else if (!run && _oil.isAnimating) {
      _oil.stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _syncOil();
    final t = widget.expansion.clamp(0.0, 1.0);
    // Labels / disc leave first; the droplet glyphs arrive last.
    final detail = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    final folded = t < 0.5;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fullWidth = constraints.maxWidth;
        final width = lerpDouble(FoldingNavBar.circleSize, fullWidth, t)!;
        final height =
            lerpDouble(FoldingNavBar.circleSize, FoldingNavBar.pillHeight, t)!;
        final radius = BorderRadius.circular(lerpDouble(
            FoldingNavBar.circleSize / 2, FoldingNavBar.pillHeight / 2, t)!);
        // Expanded pill centres; the folded droplet sits right,
        // where Sharbon catches it (v2: right 34, bottom 96).
        return Align(
          alignment: Alignment(lerpDouble(1, 0, t)!, 0),
          child: RepaintBoundary(
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Container(
                      decoration: BoxDecoration(
                        // Folded: droplet radial glass. Expanded: the
                        // v2 linear glass. Cross-faded by lerping the
                        // gradient stops' colours through alpha.
                        // Own identity + V2 touch: Btmus deep-sea
                        // field (the old plum/purple is gone).
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(
                              const Color(0xF0082A45),
                              const Color(0xF2082A45),
                              t,
                            )!,
                            Color.lerp(
                              const Color(0xF0052138),
                              const Color(0xF2052138),
                              t,
                            )!,
                            Color.lerp(
                              const Color(0xF0031728),
                              const Color(0xF5031728),
                              t,
                            )!,
                          ],
                          stops: const [0, 0.48, 1],
                        ),
                        borderRadius: radius,
                        border: Border.all(
                          color: Color.lerp(
                            const Color(0x59FAF9F5),
                            const Color(0x29FAF9F5),
                            t,
                          )!,
                        ),
                        boxShadow: [
                          const BoxShadow(
                            color: Color(0x73000000),
                            blurRadius: 44,
                            offset: Offset(0, 18),
                          ),
                          BoxShadow(
                            color: const Color(0xFF8B192E)
                                .withValues(alpha: 0.28 * (1 - t)),
                            blurRadius: 44,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: radius,
                        child: Stack(
                          children: [
                            // Sea waves behind the icons (v2 `.waves`,
                            // shrunk into the pill).
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: 0.55 * t,
                                  child: CustomPaint(
                                    painter: _BarWavesPainter(),
                                  ),
                                ),
                              ),
                            ),
                            // Item 12: sliding identity pill behind
                            // the selected tab; it travels and
                            // changes colour between tabs.
                            if (detail > 0) _slidingPill(width, detail),
                            // Item 12: folded = BT oil circle
                            // (sidebar-bubble technique: four blurred
                            // swimming bodies, breathing flow shape).
                            if (t < 1.0)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: 1.0 - detail,
                                    child: AnimatedBuilder(
                                      animation: _oil,
                                      builder: (context, _) => CustomPaint(
                                        painter: _BtOilCirclePainter(
                                          phase: BtResourceMode.low.value
                                              ? 0.25
                                              : _oil.value,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ExcludeSemantics(
                              excluding: folded,
                              child: IgnorePointer(
                                ignoring: folded,
                                child: Opacity(
                                  opacity: detail,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: _pillChildren(context, t, detail),
                                  ),
                                ),
                              ),
                            ),
                            // The folded oil circle carries the
                            // selected tab's original symbol.
                            if (t < 1.0)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: 1.0 - detail,
                                    child: Center(
                                      child: Icon(
                                        _selectedDestination.selectedIcon,
                                        color: const Color(0xFFFAF9F5),
                                        size: 24,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (widget.playbackProgress != null && t < 1.0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 1.0 - t,
                          child: CustomPaint(
                            key: const ValueKey('btmus-playback-arc'),
                            painter: _PlaybackArcPainter(
                              progress: widget.playbackProgress!,
                              colors: const [
                                Color(0xFF0E5478),
                                Color(0xFFFAF9F5),
                                Color(0xFF8B192E),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (folded)
                    Positioned.fill(
                      child: Semantics(
                        button: true,
                        label: 'Open navigation',
                        onTap: widget.onExpandTap,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onExpandTap,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// One tab is always selected (item 12): fall back to the first
  /// destination rather than showing none.
  FoldingNavDestination get _selectedDestination {
    for (final d in widget.destinations) {
      if (d.tabIndex == widget.selectedIndex) return d;
    }
    return widget.destinations.first;
  }

  int get _selectedSlot {
    final i = widget.destinations
        .indexWhere((d) => d.tabIndex == widget.selectedIndex);
    return i < 0 ? 0 : i;
  }

  /// The sliding pill (preview bt-lower-bar-only: .55s travel,
  /// colour changes with the tab). Geometry mirrors the Row:
  /// equal Expanded items split around the centre disc slot.
  Widget _slidingPill(double width, double detail) {
    final n = widget.destinations.length;
    if (n == 0) return const SizedBox.shrink();
    final split = (n / 2).ceil();
    final discSlot = 52.0 * detail;
    final itemW = (width - discSlot) / n;
    final slot = _selectedSlot;
    final left = slot < split
        ? slot * itemW
        : split * itemW + discSlot + (slot - split) * itemW;
    return AnimatedPositioned(
      duration:
          _reduceMotion ? Duration.zero : const Duration(milliseconds: 550),
      curve: const Cubic(0.2, 0.75, 0.18, 1),
      left: left + 6,
      top: 8,
      bottom: 8,
      width: math.max(0, itemW - 12),
      child: IgnorePointer(
        child: Opacity(
          opacity: detail,
          child: AnimatedContainer(
            duration: _reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 550),
            curve: const Cubic(0.2, 0.75, 0.18, 1),
            decoration: BoxDecoration(
              color: _selectedDestination.identity,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }

  /// Destinations split around the centre play disc: first half, disc,
  /// second half (v2: home / library / ▶ / import / settings).
  List<Widget> _pillChildren(BuildContext context, double t, double detail) {
    final split = (widget.destinations.length / 2).ceil();
    return [
      for (var i = 0; i < widget.destinations.length; i++) ...[
        if (i == split) _playDisc(detail),
        _item(context, widget.destinations[i], t, detail),
      ],
      if (widget.destinations.length <= split) _playDisc(detail),
    ];
  }

  Widget _playDisc(double detail) {
    final size = 44.0 * detail;
    Widget disc(bool playing, VoidCallback? onTap) => Semantics(
          button: true,
          label: playing ? 'Pause' : 'Play',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: Container(
                width: size,
                height: size,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: Alignment(-0.36, -0.44),
                    radius: 1.05,
                    colors: [
                      Color(0xFF8B192E),
                      Color(0xFF6D172A),
                      Color(0xFF47101D),
                    ],
                    stops: [0, 0.62, 1],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Color(0x8C6D172A),
                      blurRadius: 24,
                      offset: Offset(0, 9),
                    ),
                  ],
                ),
                child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 18 * detail,
                ),
              ),
            ),
          ),
        );
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 4 * detail),
        child: widget.onPlayTap != null
            ? disc(widget.isPlaying ?? false, widget.onPlayTap)
            : Consumer(
                builder: (context, ref, _) {
                  // Self-wire to the real handler; no scope / no
                  // override (tests) leaves a plain, honest disc.
                  BttAudioHandler? handler;
                  try {
                    handler = ref.watch(audioHandlerProvider);
                  } catch (_) {
                    handler = null;
                  }
                  if (handler == null) {
                    return disc(widget.isPlaying ?? false, null);
                  }
                  final h = handler;
                  return StreamBuilder<PlaybackState>(
                    stream: h.playbackState,
                    builder: (context, snap) {
                      final playing = snap.data?.playing ?? false;
                      return disc(
                        playing,
                        () => playing ? h.pause() : h.play(),
                      );
                    },
                  );
                },
              ),
      ),
    );
  }

  Widget _item(
    BuildContext context,
    FoldingNavDestination d,
    double t,
    double detail,
  ) {
    final selected = d.tabIndex == _selectedDestination.tabIndex;
    // Dominant-section text rule: beige identity pill takes deep ink,
    // dark identity pills take ivory.
    final color = selected
        ? (d.identity.computeLuminance() > 0.35
            ? const Color(0xFF052138)
            : const Color(0xFFFAF9F5))
        : const Color(0xFFFAF9F5).withValues(alpha: 0.78);
    return Expanded(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => widget.onSelected(d.tabIndex),
          borderRadius: BorderRadius.circular(999),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? d.selectedIcon : d.icon,
                color: color,
                size: lerpDouble(16, 23, t),
                shadows: null,
              ),
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: detail,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      d.label.toUpperCase(),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: color,
                            fontSize: 8,
                            letterSpacing: 1.4,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600,
                          ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The two sea waves inside the pill (v2 `.waves` paths, scaled):
/// BT blue over terracotta, low alpha, behind the icons.
class _BarWavesPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    Path wave(double base, double amp) {
      final p = Path()..moveTo(0, base);
      p.quadraticBezierTo(
          size.width * 0.25, base - amp, size.width * 0.5, base);
      p.quadraticBezierTo(
          size.width * 0.75, base + amp, size.width, base - amp * 0.4);
      p
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      return p;
    }

    canvas.drawPath(
      wave(size.height * 0.58, 9),
      Paint()..color = const Color(0xFF0E5478).withValues(alpha: 0.34),
    );
    canvas.drawPath(
      wave(size.height * 0.78, 7),
      Paint()..color = const Color(0xFF8B192E).withValues(alpha: 0.26),
    );
  }

  @override
  bool shouldRepaint(_BarWavesPainter old) => false;
}

/// Thin arc just outside the folded droplet, from twelve o'clock,
/// clockwise — the mini-player's progress, folded.
class _PlaybackArcPainter extends CustomPainter {
  final double progress;
  final List<Color> colors;

  const _PlaybackArcPainter({required this.progress, required this.colors});

  @override
  void paint(Canvas canvas, Size size) {
    final p = progress.clamp(0.0, 1.0);
    final diameter = math.min(size.width, size.height) + 6;
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: diameter,
      height: diameter,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: colors,
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
    // A loaded track at 0:00 still shows a breath of arc, never nothing.
    canvas.drawArc(
        rect, -math.pi / 2, math.pi * 2 * math.max(p, 0.015), false, paint);
  }

  @override
  bool shouldRepaint(_PlaybackArcPainter old) =>
      old.progress != progress || old.colors != colors;
}

/// The folded bar's BT oil (item 12, sidebar-bubble technique):
/// four blurred bodies — ivory, bright blue, deep blue, crimson —
/// swimming inside a breathing flow shape. Cheap: one CustomPaint,
/// no BackdropFilter; frozen by the caller in low-resources mode.
class _BtOilCirclePainter extends CustomPainter {
  const _BtOilCirclePainter({required this.phase});

  /// 0..1 drift phase.
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2;
    final breathe = 1 + 0.03 * math.sin(phase * math.pi * 2);
    final shape = RRect.fromRectAndRadius(
      Rect.fromCircle(center: c, radius: r * breathe),
      Radius.circular(r * 0.92),
    );
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF022644),
    );
    void body(double fx, double fy, double fr, Color color, double speed) {
      final a = phase * math.pi * 2 * speed;
      final centre = Offset(
        size.width * fx + math.cos(a) * r * 0.16,
        size.height * fy + math.sin(a * 1.3) * r * 0.14,
      );
      canvas.drawCircle(
        centre,
        r * fr,
        Paint()
          ..color = color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.34),
      );
    }

    body(0.30, 0.26, 0.62, const Color(0xFFFAF9F5), 1);
    body(0.76, 0.34, 0.66, const Color(0xFF0E5478), -0.8);
    body(0.34, 0.82, 0.7, const Color(0xFF084A78), 0.6);
    body(0.82, 0.84, 0.58, const Color(0xFF8B192E), -1.1);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BtOilCirclePainter old) => old.phase != phase;
}
