// Btmus 3.2 — the folding lower bar, deterministic (audit Variant A).
//
// Ahmed's rule, made exact: scrolling shows the full floating pill
// (Home / Library / Connect / Import); the pill folds into one gold-ringed
// circle exactly 500 ms after the LAST scroll update; tapping the circle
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

import 'package:flutter/material.dart';
import 'package:btmu/app/btt_motion.dart';
import 'package:btmu/app/theme/btt_theme.dart';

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

  const FoldingNavDestination({
    required this.tabIndex,
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// The bar itself, driven by [expansion] (1 = full pill, 0 = circle).
///
/// One continuous glass shape: plum gradient, gold-tinted border, the
/// selected oval lit gold-and-violet with the BT thread under its label.
/// Folded it is the mockup's circle — gold inner ring, the current tab's
/// glyph, and (when a track is loaded) a gold playback arc just outside,
/// so playback is never lost silently; tapping it restores the pill and
/// the mini-player with its controls. Gradient glass only, no
/// BackdropFilter: a live blur over a scrolling list is the one cost a
/// low-end phone should not pay for chrome.
class FoldingNavBar extends StatelessWidget {
  final double expansion;
  final int selectedIndex;
  final List<FoldingNavDestination> destinations;
  final ValueChanged<int> onSelected;
  final VoidCallback onExpandTap;

  /// 0..1 playback progress, or null when no track is loaded.
  final double? playbackProgress;

  const FoldingNavBar({
    super.key,
    required this.expansion,
    required this.selectedIndex,
    required this.destinations,
    required this.onSelected,
    required this.onExpandTap,
    this.playbackProgress,
  });

  static const double circleSize = 68;
  static const double pillHeight = 72;

  @override
  Widget build(BuildContext context) {
    final t = expansion.clamp(0.0, 1.0);
    // Labels / oval leave first; the circle glyph and ring arrive last.
    final detail = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    final folded = t < 0.5;
    final selected = destinations.firstWhere(
      (d) => d.tabIndex == selectedIndex,
      orElse: () => destinations.first,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final fullWidth = constraints.maxWidth;
        final width = lerpDouble(circleSize, fullWidth, t)!;
        final height = lerpDouble(circleSize, pillHeight, t)!;
        return Center(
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
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color.lerp(BttColors.plum, BttColors.gold, 0.10)!
                                .withValues(alpha: 0.96),
                            BttColors.bgElevated.withValues(alpha: 0.97),
                            BttColors.bgObsidian.withValues(alpha: 0.98),
                          ],
                          stops: const [0, 0.55, 1],
                        ),
                        borderRadius: BorderRadius.circular(height / 2),
                        border: Border.all(
                          color: BttColors.gold
                              .withValues(alpha: 0.24 + 0.2 * (1 - t)),
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x7007030E),
                            blurRadius: 34,
                            offset: Offset(0, 16),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          ExcludeSemantics(
                            excluding: folded,
                            child: IgnorePointer(
                              ignoring: folded,
                              child: Opacity(
                                opacity: detail,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    for (final d in destinations)
                                      _item(context, d, t, detail),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // The folded circle: gold inner ring + the
                          // current tab's glyph (mockup 07).
                          if (t < 1.0)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Opacity(
                                  opacity: 1.0 - detail,
                                  child: Container(
                                    margin: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: BttColors.gold
                                            .withValues(alpha: 0.55),
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Icon(
                                      selected.selectedIcon,
                                      color: BttColors.goldBright,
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
                  if (playbackProgress != null && t < 1.0)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Opacity(
                          opacity: 1.0 - t,
                          child: CustomPaint(
                            key: const ValueKey('btmus-playback-arc'),
                            painter: _PlaybackArcPainter(
                              progress: playbackProgress!,
                              colors: [
                                BttColors.goldDeep,
                                BttColors.goldBright,
                                BttColors.gold,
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
                        onTap: onExpandTap,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onExpandTap,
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

  Widget _item(
    BuildContext context,
    FoldingNavDestination d,
    double t,
    double detail,
  ) {
    final selected = selectedIndex == d.tabIndex;
    final color = selected ? BttColors.goldBright : BttColors.textSecondary;
    return Expanded(
      child: Padding(
        padding: EdgeInsets.all(6 * t),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => onSelected(d.tabIndex),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              decoration: BoxDecoration(
                gradient: selected
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          BttColors.gold.withValues(alpha: 0.20 * detail),
                          BttColors.accentViolet
                              .withValues(alpha: 0.22 * detail),
                          BttColors.accentMagenta
                              .withValues(alpha: 0.13 * detail),
                        ],
                      )
                    : null,
                borderRadius: BorderRadius.circular(999),
                border: selected
                    ? Border.all(
                        color: BttColors.gold.withValues(alpha: 0.22 * detail))
                    : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? d.selectedIcon : d.icon,
                    color: color,
                    size: lerpDouble(16, 22, t),
                  ),
                  ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: detail,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(height: 3),
                          Text(
                            d.label.toUpperCase(),
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  color: color,
                                  fontSize: 8.5,
                                  letterSpacing: 1.6,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                          ),
                          const SizedBox(height: 3),
                          Container(
                            width: 20,
                            height: 2,
                            decoration: BoxDecoration(
                              // The BT thread: the monogram gradient's
                              // one appearance in the chrome.
                              gradient:
                                  selected ? BttColors.accentGradient : null,
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Thin gold arc just outside the folded circle, from twelve o'clock,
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
