// Btmus 3.1 — the folding lower bar.
//
// Ahmed's spec, exactly: scrolling shows the full floating pill
// (Home / Import / Library); when scrolling stops the pill folds into
// one 64 px circle holding the three mini glyphs; tapping the circle
// brings the full bar back. The whole circle is the tap target — three
// honest 44 px buttons cannot fit inside it, so navigation only happens
// in the expanded state.
//
// Behaviour decisions (documented, testable in folding_bar_test.dart):
// - Initial state is EXPANDED and it does not fold on its own until the
//   first scroll ends (or the user picks a tab / tap-expands). A first
//   launch must show the navigation; a screen too short to scroll still
//   has a usable bar, and tap-to-expand never depends on scrolling.
// - Scroll end → fold after [BttMotion.foldIdleDelay] (900 ms). A new
//   scroll start/update cancels a pending fold and re-expands, even
//   mid-fold. A finger held still mid-drag sends no scroll end, so the
//   bar stays — "stopped" means the scroll actually ended.
// - Tap-expand (and a tab choice) gets [BttMotion.expandGraceDelay]
//   (4 s) before folding again, not 900 ms: the user just asked for the
//   bar and needs time to choose.
// - Reduced motion ([MediaQueryData.disableAnimations]): the state
//   machine is identical, the travel durations are zero — instant,
//   still fully functional.
// - Haptic on tap-expand only (in the shell), never on scroll or fold.
//
// This file holds the pure state machine ([FoldingBarController], timers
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
  void Function()? _cancelPendingFold;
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

  /// A primary vertical scroll started or moved: show the pill and
  /// cancel any pending fold (including one about to fire mid-fold).
  void onScrollActivity() {
    _cancelFold();
    _scrolling = true;
    _setExpanded(true);
  }

  /// The scroll actually ended: fold after the idle delay.
  void onScrollEnd() {
    _scrolling = false;
    _scheduleFold(BttMotion.foldIdleDelay);
  }

  /// The circle was tapped: bring the pill back, with grace to choose.
  void expandByTap() {
    _cancelFold();
    _setExpanded(true);
    if (!_scrolling) _scheduleFold(BttMotion.expandGraceDelay);
  }

  /// A tab was chosen in the expanded bar: same grace, then rest.
  void onTabSelected() {
    if (!_scrolling) _scheduleFold(BttMotion.expandGraceDelay);
  }

  /// Hold the pill (and the mini-player above it) open with no pending
  /// fold — used while the full player sheet is up, so its Hero artwork
  /// always lands back on a visible mini-player.
  void holdExpanded() {
    _cancelFold();
    _setExpanded(true);
  }

  void _scheduleFold(Duration delay) {
    _cancelFold();
    _cancelPendingFold = _schedule(delay, () {
      _cancelPendingFold = null;
      if (!_disposed && !_scrolling) _setExpanded(false);
    });
  }

  void _cancelFold() {
    _cancelPendingFold?.call();
    _cancelPendingFold = null;
  }

  void _setExpanded(bool value) {
    if (_expanded == value) return;
    _expanded = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelFold();
    super.dispose();
  }
}

/// Feed a scroll notification to [controller]. Only the primary
/// vertical scroll counts: horizontal rows (recently played, library
/// chips) and nested scrollables are filtered out by axis and depth.
/// Always returns false — the notification keeps bubbling.
bool handleFoldingBarScroll(
  FoldingBarController controller,
  ScrollNotification notification,
) {
  if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
    return false;
  }
  if (notification is ScrollStartNotification ||
      notification is ScrollUpdateNotification ||
      notification is OverscrollNotification) {
    controller.onScrollActivity();
  } else if (notification is ScrollEndNotification) {
    controller.onScrollEnd();
  }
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
/// It is one continuous shape, not a crossfade of two widgets: the same
/// three glyphs travel inwards, the labels and the selected oval fade
/// out early, and the pill's radius becomes the circle's. Folded, a thin
/// gradient playback arc ([playbackProgress], null when nothing is
/// loaded) sits just outside the circle — the mini-player, folded.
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

  static const double circleSize = 64;
  static const double pillHeight = 68;

  @override
  Widget build(BuildContext context) {
    final t = expansion.clamp(0.0, 1.0);
    // Labels / oval leave first, so the last of the travel is three
    // quiet glyphs closing into the circle.
    final detail = ((t - 0.35) / 0.65).clamp(0.0, 1.0);
    final folded = t < 0.5;

    return LayoutBuilder(
      builder: (context, constraints) {
        final fullWidth = constraints.maxWidth;
        final width = lerpDouble(circleSize, fullWidth, t)!;
        final height = lerpDouble(circleSize, pillHeight, t)!;
        return Center(
          child: SizedBox(
            width: width,
            height: height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: BttColors.bgElevated,
                      borderRadius: BorderRadius.circular(height / 2),
                      border: Border.all(color: BttColors.borderStrong),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x66000000),
                          blurRadius: 20,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    child: ExcludeSemantics(
                      excluding: folded,
                      child: IgnorePointer(
                        ignoring: folded,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final d in destinations)
                              _item(context, d, t, detail),
                          ],
                        ),
                      ),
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
                            colors: BttColors.accentGradient.colors,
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
    final color = selected ? BttColors.textPrimary : BttColors.textSecondary;
    return Expanded(
      child: Padding(
        // The selected oval's inset closes with the fold.
        padding: EdgeInsets.all(5 * t),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () => onSelected(d.tabIndex),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              decoration: BoxDecoration(
                color: selected
                    ? BttColors.bgCardHighlight.withValues(alpha: detail)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? d.selectedIcon : d.icon,
                    color: color,
                    size: lerpDouble(16, 23, t),
                  ),
                  // Label space collapses with the fold; the gradient
                  // rule under the selected label is the one jewel.
                  ClipRect(
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: detail,
                      child: Opacity(
                        opacity: detail,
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
                                  .labelSmall
                                  ?.copyWith(
                                    color: color,
                                    fontSize: 10,
                                    letterSpacing: 1.6,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                            ),
                            const SizedBox(height: 3),
                            Container(
                              width: 18,
                              height: 2,
                              decoration: BoxDecoration(
                                gradient:
                                    selected ? BttColors.accentGradient : null,
                                borderRadius: BorderRadius.circular(1),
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
          ),
        ),
      ),
    );
  }
}

/// Thin gradient arc just outside the folded circle, from twelve
/// o'clock, clockwise — the mini-player's progress, folded.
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
      ..strokeWidth = 2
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
