// BT Flow controls — Ahmed, 2026-12-25.
//
// Shape and interaction from the BT Flow UI Kit v2.1, colours from
// the two-layer blue + beige system in bt_flow_tokens.dart. Kit
// choreography adapted to Flutter, dazzling but cheap enough for an
// XS Max-class phone:
//
//   * organic asymmetric silhouettes (pill / round with one tucked
//     corner) that morph briefly on press;
//   * the highlight current — a liquid lobe that sweeps up across
//     the surface on press, half-rises on hover, settles on release;
//   * a centre bloom and a restrained icon micro-motion;
//   * toggle thumb glides, select chevron rotates, segmented
//     selection transitions its surface;
//   * prefers-reduced-motion respected (MediaQuery.disableAnimations):
//     state still changes, animation does not run.
//
// Built on Listener like BttPressScale, so a control never enters the
// gesture arena or steals its row's tap. No shaders, no
// BackdropFilter, nothing per-row beyond implicit animations that
// only run while pressed/hovered — list scrolling cost is unchanged,
// and every control sits in its own RepaintBoundary. Hit targets are
// 44px+ even when the visible shape is smaller. Labels are Plus Jakarta Sans (Ahmed 2026-12-25);
// big Instrument Serif titles live on the screens, never in buttons.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';

const _flowDuration = Duration(milliseconds: 260);
const _sweepDuration = Duration(milliseconds: 520);
const _flowCurve = Curves.easeOutCubic;

/// Shared press/hover state for the Flow choreography.
mixin _FlowPress<T extends StatefulWidget> on State<T> {
  bool pressed = false;
  bool hovered = false;

  void _set({bool? pressedValue, bool? hoveredValue}) {
    final nextPressed = pressedValue ?? pressed;
    final nextHovered = hoveredValue ?? hovered;
    if ((nextPressed != pressed || nextHovered != hovered) && mounted) {
      setState(() {
        pressed = nextPressed;
        hovered = nextHovered;
      });
    }
  }

  /// Listener + MouseRegion around [child]: press morph/bloom and the
  /// hover half-sweep, without entering the gesture arena.
  Widget pressListener({required Widget child, required bool enabled}) {
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: enabled ? (_) => _set(hoveredValue: true) : null,
      onExit: (_) => _set(hoveredValue: false, pressedValue: false),
      child: Listener(
        onPointerDown: enabled ? (_) => _set(pressedValue: true) : null,
        onPointerUp: (_) => _set(pressedValue: false),
        onPointerCancel: (_) => _set(pressedValue: false),
        child: child,
      ),
    );
  }
}

enum _FlowShape { pill, round }

/// Organic radius for [shape] at [height]; one tucked corner at rest,
/// the tuck travelling while pressed (kit bt-shape keyframes).
BorderRadius _flowRadius(_FlowShape shape, double height, bool pressed) {
  switch (shape) {
    case _FlowShape.pill:
      return pressed
          ? const BorderRadius.only(
              topLeft: Radius.circular(26),
              topRight: Radius.circular(18),
              bottomRight: Radius.circular(26),
              bottomLeft: Radius.circular(22),
            )
          : const BorderRadius.only(
              topLeft: Radius.circular(26),
              topRight: Radius.circular(26),
              bottomRight: Radius.circular(26),
              bottomLeft: Radius.circular(14),
            );
    case _FlowShape.round:
      final r = height / 2;
      return pressed
          ? BorderRadius.only(
              topLeft: Radius.circular(r),
              topRight: Radius.circular(r * 0.68),
              bottomRight: Radius.circular(r),
              bottomLeft: Radius.circular(r * 0.84),
            )
          : BorderRadius.only(
              topLeft: Radius.circular(r),
              topRight: Radius.circular(r),
              bottomRight: Radius.circular(r),
              bottomLeft: Radius.circular(r * 0.62),
            );
  }
}

/// The one Flow surface every button is built from: rest gradient,
/// sweeping current lobe, centre bloom, morphing silhouette, ink
/// that flips while the current covers the surface.
class _BtFlowSurface extends StatefulWidget {
  final Gradient? restGradient;
  final Color? restColor;
  final Gradient sweepGradient;
  final Color bloomColor;
  final Color restInk;
  final Color pressedInk;
  final Color? borderColor;
  final double borderWidth;
  final Color? shadowColor;
  final VoidCallback? onPressed;
  final String semanticLabel;
  final String? tooltip;
  final bool? selected;
  final bool? expanded;
  final _FlowShape shape;
  final double minHeight;
  final double? fixedWidth;
  final double hitHeight;
  final double hitWidth;
  final bool expand;
  final EdgeInsetsGeometry padding;
  final Widget Function(Color ink, bool pressed) contentBuilder;

  const _BtFlowSurface({
    required this.restGradient,
    this.restColor,
    required this.sweepGradient,
    required this.bloomColor,
    required this.restInk,
    required this.pressedInk,
    this.borderColor,
    this.borderWidth = 1,
    this.shadowColor,
    required this.onPressed,
    required this.semanticLabel,
    this.tooltip,
    this.selected,
    this.expanded,
    this.shape = _FlowShape.pill,
    this.minHeight = 48,
    this.fixedWidth,
    this.hitHeight = 44,
    this.hitWidth = 44,
    this.expand = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
    required this.contentBuilder,
  });

  @override
  State<_BtFlowSurface> createState() => _BtFlowSurfaceState();
}

class _BtFlowSurfaceState extends State<_BtFlowSurface>
    with _FlowPress<_BtFlowSurface> {
  // Ahmed 2026-12-25 dominant-section rule: whole-label ink flips
  // only when the sweeping colour actually takes most of the button,
  // never immediately on press, never split per letter.
  bool _sweepDominant = false;
  Timer? _dominanceTimer;

  @override
  void dispose() {
    _dominanceTimer?.cancel();
    super.dispose();
  }

  void _syncDominance(bool active, bool reduceMotion) {
    if (reduceMotion) {
      _sweepDominant = active;
      return;
    }
    if (active && !_sweepDominant && _dominanceTimer == null) {
      _dominanceTimer = Timer(const Duration(milliseconds: 210), () {
        _dominanceTimer = null;
        if (mounted && pressed) setState(() => _sweepDominant = true);
      });
    } else if (!active && _sweepDominant && _dominanceTimer == null) {
      _dominanceTimer = Timer(const Duration(milliseconds: 160), () {
        _dominanceTimer = null;
        if (mounted && !pressed) setState(() => _sweepDominant = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion ? Duration.zero : _flowDuration;
    final sweepDuration = reduceMotion ? Duration.zero : _sweepDuration;
    final active = enabled && pressed;
    final hovering = enabled && hovered && !pressed;
    final radius = _flowRadius(widget.shape, widget.minHeight, active);
    // Kit lobe positions: parked below the surface, half-risen on
    // hover, swept across on press.
    final sweepAlignment = active
        ? const Alignment(0.15, 0.42)
        : hovering
            ? const Alignment(0.35, 1.02)
            : const Alignment(0.45, 1.85);
    _syncDominance(active, reduceMotion);
    final ink = _sweepDominant ? widget.pressedInk : widget.restInk;

    Widget surface = AnimatedContainer(
      duration: duration,
      curve: _flowCurve,
      width: widget.expand ? double.infinity : widget.fixedWidth,
      constraints: BoxConstraints(minHeight: widget.minHeight),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: widget.restGradient == null ? widget.restColor : null,
        gradient: widget.restGradient,
        borderRadius: radius,
        border: widget.borderColor == null
            ? null
            : Border.all(color: widget.borderColor!, width: widget.borderWidth),
        boxShadow: widget.shadowColor == null
            ? null
            : [
                BoxShadow(
                  color: widget.shadowColor!
                      .withValues(alpha: active ? 0.55 : hovering ? 0.42 : 0.32),
                  blurRadius: active ? 24 : 16,
                  offset: Offset(0, active ? 6 : 9),
                ),
              ],
      ),
      // Full-bleed stack so the current sweeps edge to edge, even on
      // round discs whose glyph is far smaller than the surface.
      child: SizedBox(
        width: widget.fixedWidth,
        height: widget.minHeight,
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
          alignment: Alignment.center,
          children: [
            // Layer 2: the liquid current sweeping up.
            Positioned.fill(
              child: AnimatedAlign(
                alignment: sweepAlignment,
                duration: sweepDuration,
                curve: _flowCurve,
                child: FractionallySizedBox(
                  widthFactor: 1.4,
                  heightFactor: 0.98,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: widget.sweepGradient,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.elliptical(260, 130),
                        topRight: Radius.elliptical(260, 130),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Centre bloom on press.
            AnimatedScale(
              scale: active ? 1.0 : 0.2,
              duration: duration,
              curve: _flowCurve,
              child: AnimatedOpacity(
                opacity: active ? 0.30 : 0.0,
                duration: duration,
                child: Container(
                  width: widget.minHeight * 0.85,
                  height: widget.minHeight * 0.85,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        widget.bloomColor,
                        widget.bloomColor.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: widget.padding,
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: ink),
                duration: duration,
                curve: _flowCurve,
                builder: (context, animatedInk, _) => ExcludeSemantics(
                  child: widget.contentBuilder(animatedInk ?? ink, active),
                ),
              ),
            ),
            ],
          ),
        ),
      ),
    );

    if (!widget.expand && widget.fixedWidth == null) {
      surface = IntrinsicWidth(child: surface);
    }

    surface = AnimatedScale(
      scale: reduceMotion
          ? 1.0
          : active
              ? 0.965
              : hovering
                  ? 1.012
                  : 1.0,
      duration: duration,
      curve: _flowCurve,
      child: AnimatedOpacity(
        opacity: enabled ? 1.0 : 0.5,
        duration: duration,
        child: surface,
      ),
    );

    surface = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onPressed,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: widget.hitHeight,
          minWidth: widget.hitWidth,
        ),
        child: Align(
          alignment: Alignment.center,
          widthFactor: widget.expand ? null : 1,
          heightFactor: 1,
          child: surface,
        ),
      ),
    );

    surface = Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      expanded: widget.expanded,
      label: widget.semanticLabel,
      onTap: enabled ? widget.onPressed : null,
      child: pressListener(child: surface, enabled: enabled),
    );

    if (widget.tooltip != null) {
      surface = Tooltip(message: widget.tooltip!, child: surface);
    }
    return RepaintBoundary(child: surface);
  }
}

/// Icon with the kit micro-motion: a restrained dip-and-turn on press.
class _FlowIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color color;
  final bool pressed;

  const _FlowIcon({
    required this.icon,
    required this.size,
    required this.color,
    required this.pressed,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return AnimatedScale(
      scale: pressed && !reduceMotion ? 0.86 : 1.0,
      duration: reduceMotion ? Duration.zero : _flowDuration,
      curve: _flowCurve,
      child: AnimatedRotation(
        turns: pressed && !reduceMotion ? -0.03 : 0,
        duration: reduceMotion ? Duration.zero : _flowDuration,
        curve: _flowCurve,
        child: Icon(icon, size: size, color: color),
      ),
    );
  }
}

/// Label (+ optional leading/trailing glyphs) shared by pill buttons.
Widget _pillContent({
  required String label,
  required Color ink,
  required bool pressed,
  IconData? icon,
  Widget? trailing,
  bool compact = false,
  bool centre = true,
}) {
  return Row(
    mainAxisSize: centre ? MainAxisSize.min : MainAxisSize.max,
    mainAxisAlignment:
        centre ? MainAxisAlignment.center : MainAxisAlignment.start,
    children: [
      if (icon != null) ...[
        _FlowIcon(
            icon: icon, size: compact ? 16 : 18, color: ink, pressed: pressed),
        const SizedBox(width: 8),
      ],
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: compact ? 13 : 14.5,
            fontWeight: FontWeight.w700,
            color: ink,
          ),
        ),
      ),
      if (trailing != null) ...[
        const SizedBox(width: 8),
        trailing,
      ],
    ],
  );
}

/// Primary: the two layers of blue. Dark sea — deep-blue surface,
/// ivory ink, highlight current sweeping on press/hover. Pale —
/// beige surface, deep-blue ink, the blue current sweeping across
/// and the ink flipping to ivory while it covers the surface.
class BtFlowPrimaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool compact;
  final bool expand;
  final String? semanticLabel;

  const BtFlowPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.compact = false,
    this.expand = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: palette.primaryGradient,
      sweepGradient: palette.primarySweepGradient,
      bloomColor: palette.blueCurrentBright,
      restInk: palette.primaryInk,
      pressedInk: palette.primaryPressedInk,
      borderColor: palette.isDay
          ? palette.blueDeep.withValues(alpha: 0.18)
          : palette.blueCurrentBright.withValues(alpha: 0.45),
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel: semanticLabel ?? label,
      minHeight: compact ? 38 : 48,
      expand: expand,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 15 : 20,
        vertical: compact ? 8 : 12,
      ),
      contentBuilder: (ink, pressed) => _pillContent(
        label: label,
        ink: ink,
        pressed: pressed,
        icon: icon,
        compact: compact,
      ),
    );
  }
}

/// Secondary: the beige one. Warm ivory -> beige in day and dark,
/// deep-blue ink, a quieter deeper-beige current on press.
class BtFlowSecondaryButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool compact;
  final bool expand;
  final String? semanticLabel;

  const BtFlowSecondaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.compact = false,
    this.expand = false,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: palette.secondaryGradient,
      sweepGradient: palette.secondarySweepGradient,
      bloomColor: BtFlowColors.ivory,
      restInk: palette.secondaryInk,
      pressedInk: palette.secondaryInk,
      borderColor: palette.beigeDeep.withValues(alpha: 0.7),
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel: semanticLabel ?? label,
      minHeight: compact ? 38 : 48,
      expand: expand,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 15 : 20,
        vertical: compact ? 8 : 12,
      ),
      contentBuilder: (ink, pressed) => _pillContent(
        label: label,
        ink: ink,
        pressed: pressed,
        icon: icon,
        compact: compact,
      ),
    );
  }
}

/// Destructive emphasis: the one place a filled crimson pill leads
/// outside Add/selected. Visible, never dominant.
class BtFlowDestructiveButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool compact;
  final bool expand;

  const BtFlowDestructiveButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.compact = false,
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: palette.accentGradient,
      sweepGradient: LinearGradient(
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
        colors: [palette.crimson, BtFlowColors.crimsonDeep],
      ),
      bloomColor: palette.crimsonBright,
      restInk: BtFlowColors.ivory,
      pressedInk: BtFlowColors.ivory,
      borderColor: palette.accent.withValues(alpha: 0.6),
      shadowColor: BtFlowColors.crimsonDeep,
      onPressed: onPressed,
      semanticLabel: label,
      minHeight: compact ? 38 : 48,
      expand: expand,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 15 : 20,
        vertical: compact ? 8 : 12,
      ),
      contentBuilder: (ink, pressed) => _pillContent(
        label: label,
        ink: ink,
        pressed: pressed,
        icon: icon,
        compact: compact,
      ),
    );
  }
}

/// The existing pill API, restyled into the system: [filled] is the
/// single crimson action (Add to playlist / Done); otherwise the
/// beige secondary. Behaviour and call sites unchanged.
class BtFlowPillButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool filled;

  /// Compact height for chip rows (Select / Done beside the segments).
  /// The visible shape is 38px; the hit target stays 44px.
  final bool compact;

  const BtFlowPillButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.filled = false,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    if (filled) {
      return BtFlowDestructiveButton(
        label: label,
        icon: icon,
        onPressed: onPressed,
        compact: compact,
      );
    }
    return BtFlowSecondaryButton(
      label: label,
      icon: icon,
      onPressed: onPressed,
      compact: compact,
    );
  }
}

/// Command: a labelled pill that opens something — trailing chevron,
/// rotating when [expanded] is given (Player options, Volume line).
/// [primary] picks the two-layer blue, otherwise the beige pair.
class BtFlowCommandButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool? expanded;
  final bool primary;
  final bool compact;
  final bool expand;
  final VoidCallback? onPressed;
  final String? semanticLabel;

  const BtFlowCommandButton({
    super.key,
    required this.label,
    this.icon,
    this.trailingIcon,
    this.expanded,
    this.primary = false,
    this.compact = false,
    this.expand = false,
    required this.onPressed,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient:
          primary ? palette.primaryGradient : palette.secondaryGradient,
      sweepGradient:
          primary ? palette.primarySweepGradient : palette.secondarySweepGradient,
      bloomColor: primary ? palette.blueCurrentBright : BtFlowColors.ivory,
      restInk: primary ? palette.primaryInk : palette.secondaryInk,
      pressedInk: primary ? palette.primaryPressedInk : palette.secondaryInk,
      borderColor: primary
          ? (palette.isDay
              ? palette.blueDeep.withValues(alpha: 0.18)
              : palette.blueCurrentBright.withValues(alpha: 0.45))
          : palette.beigeDeep.withValues(alpha: 0.7),
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel: semanticLabel ?? label,
      expanded: expanded,
      minHeight: compact ? 38 : 48,
      expand: expand,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 20,
        vertical: compact ? 8 : 12,
      ),
      contentBuilder: (ink, pressed) => _pillContent(
        label: label,
        ink: ink,
        pressed: pressed,
        icon: icon,
        compact: compact,
        trailing: _chevron(context, ink),
      ),
    );
  }

  Widget? _chevron(BuildContext context, Color ink) {
    if (expanded != null) {
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      return AnimatedRotation(
        turns: expanded! ? 0.5 : 0,
        duration: reduceMotion ? Duration.zero : _flowDuration,
        curve: _flowCurve,
        child: Icon(Icons.keyboard_arrow_down_rounded,
            size: compact ? 17 : 19, color: ink),
      );
    }
    if (trailingIcon != null) {
      return Icon(trailingIcon, size: compact ? 16 : 18, color: ink);
    }
    return null;
  }
}

/// Select: current value + rotating chevron, beige surface. Opens a
/// menu/sheet owned by the caller; [expanded] drives the chevron and
/// the semantics state.
class BtFlowSelectButton extends StatelessWidget {
  final String label;
  final String? value;
  final IconData? icon;
  final bool expanded;
  final bool compact;
  final bool expand;
  final VoidCallback? onPressed;
  final String? semanticLabel;

  const BtFlowSelectButton({
    super.key,
    required this.label,
    this.value,
    this.icon,
    this.expanded = false,
    this.compact = false,
    this.expand = false,
    required this.onPressed,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return _BtFlowSurface(
      restGradient: palette.secondaryGradient,
      sweepGradient: palette.secondarySweepGradient,
      bloomColor: BtFlowColors.ivory,
      restInk: palette.secondaryInk,
      pressedInk: palette.secondaryInk,
      borderColor: palette.beigeDeep.withValues(alpha: 0.7),
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel:
          semanticLabel ?? (value == null ? label : '$label, $value'),
      expanded: expanded,
      minHeight: compact ? 38 : 48,
      expand: expand,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 14 : 18,
        vertical: compact ? 8 : 12,
      ),
      contentBuilder: (ink, pressed) => Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (icon != null) ...[
            _FlowIcon(
                icon: icon!,
                size: compact ? 16 : 18,
                color: ink,
                pressed: pressed),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: compact ? 13 : 14.5,
                fontWeight: FontWeight.w700,
                color: ink,
              ),
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            Text(
              value!,
              maxLines: 1,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: compact ? 13 : 14,
                fontWeight: FontWeight.w600,
                color: ink.withValues(alpha: 0.72),
              ),
            ),
          ],
          const SizedBox(width: 6),
          AnimatedRotation(
            turns: expanded ? 0.5 : 0,
            duration: reduceMotion ? Duration.zero : _flowDuration,
            curve: _flowCurve,
            child: Icon(Icons.keyboard_arrow_down_rounded,
                size: compact ? 17 : 19, color: ink),
          ),
        ],
      ),
    );
  }
}

/// Round/icon control styles. [field] sits on the sea (translucent
/// deep blue / pale beige), [beige] is the beige disc, [primary] the
/// two-layer blue disc, [crimson] the accent disc (plus family).
enum BtFlowIconStyle { field, beige, primary, crimson }

class BtFlowIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final BtFlowIconStyle style;

  /// Selected/active state (shuffle, repeat, favourite): crimson
  /// ring + crimson glyph — the accent doing its one job.
  final bool active;

  const BtFlowIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 48,
    this.iconSize,
    this.style = BtFlowIconStyle.field,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    Gradient? gradient;
    Color? color;
    Gradient sweep;
    Color ink;
    Color pressedInk;
    Color border;
    switch (style) {
      case BtFlowIconStyle.field:
        color = palette.fieldSurface;
        sweep = palette.primarySweepGradient;
        ink = palette.fieldInk;
        pressedInk = BtFlowColors.ivory;
        border = palette.fieldBorder;
      case BtFlowIconStyle.beige:
        gradient = palette.secondaryGradient;
        sweep = palette.secondarySweepGradient;
        ink = palette.secondaryInk;
        pressedInk = palette.secondaryInk;
        border = palette.beigeDeep.withValues(alpha: 0.7);
      case BtFlowIconStyle.primary:
        gradient = palette.primaryGradient;
        sweep = palette.primarySweepGradient;
        ink = palette.primaryInk;
        pressedInk = palette.primaryPressedInk;
        border = palette.blueCurrentBright.withValues(alpha: 0.45);
      case BtFlowIconStyle.crimson:
        gradient = palette.accentGradient;
        sweep = LinearGradient(
          begin: Alignment.bottomRight,
          end: Alignment.topLeft,
          colors: [palette.crimson, BtFlowColors.crimsonDeep],
        );
        ink = BtFlowColors.ivory;
        pressedInk = BtFlowColors.ivory;
        border = palette.accent.withValues(alpha: 0.6);
    }
    return _BtFlowSurface(
      restGradient: gradient,
      restColor: color,
      sweepGradient: sweep,
      bloomColor:
          style == BtFlowIconStyle.crimson ? palette.accent : palette.blueCurrentBright,
      restInk: active && style != BtFlowIconStyle.crimson ? palette.accent : ink,
      pressedInk: pressedInk,
      borderColor: active ? palette.accent.withValues(alpha: 0.85) : border,
      borderWidth: active ? 1.6 : 1,
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel: tooltip,
      tooltip: tooltip,
      selected: active,
      shape: _FlowShape.round,
      minHeight: size,
      fixedWidth: size,
      hitHeight: size < 44 ? 44 : size,
      hitWidth: size < 44 ? 44 : size,
      padding: EdgeInsets.zero,
      contentBuilder: (inkColor, pressed) => _FlowIcon(
        icon: icon,
        size: iconSize ?? size * 0.42,
        color: inkColor,
        pressed: pressed,
      ),
    );
  }
}

/// Media: the play/pause disc. Two blue layers in a radial pour with
/// a beige ring — the blue + beige pair at its most visible — and
/// the highlight current sweeping on press. Ivory glyph.
class BtFlowMediaButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;

  const BtFlowMediaButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 82,
    this.iconSize,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: RadialGradient(
        center: const Alignment(-0.35, -0.45),
        radius: 1.25,
        colors: [
          palette.blueCurrentBright,
          palette.blueBase,
          palette.blueDeep,
        ],
        stops: const [0, 0.52, 1],
      ),
      sweepGradient: palette.primarySweepGradient,
      bloomColor: palette.blueCurrentBright,
      restInk: BtFlowColors.ivory,
      pressedInk: BtFlowColors.ivory,
      borderColor: palette.beige.withValues(alpha: 0.85),
      borderWidth: 1.5,
      shadowColor: palette.blueDeep,
      onPressed: onPressed,
      semanticLabel: tooltip,
      tooltip: tooltip,
      shape: _FlowShape.round,
      minHeight: size,
      fixedWidth: size,
      hitHeight: size < 44 ? 44 : size,
      hitWidth: size < 44 ? 44 : size,
      padding: EdgeInsets.zero,
      contentBuilder: (ink, pressed) => _FlowIcon(
        icon: icon,
        size: iconSize ?? size * 0.44,
        color: ink,
        pressed: pressed,
      ),
    );
  }
}

/// The per-song plus: beige organic disc, crimson plus, crimson ring.
/// Tap adds that specific song to a playlist (picker). 44px hit
/// target, 38px visible shape so rows keep their fixed extent.
class BtFlowPlusButton extends StatelessWidget {
  final VoidCallback onPressed;
  final String semanticLabel;

  const BtFlowPlusButton({
    super.key,
    required this.onPressed,
    this.semanticLabel = 'Add to playlist',
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: palette.secondaryGradient,
      sweepGradient: LinearGradient(
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
        colors: [
          palette.accent.withValues(alpha: 0.30),
          palette.accent.withValues(alpha: 0.05),
        ],
      ),
      bloomColor: palette.accent,
      restInk: palette.accent,
      pressedInk: palette.accent,
      borderColor: palette.accent.withValues(alpha: 0.65),
      borderWidth: 1.2,
      shadowColor: BtFlowColors.crimsonDeep,
      onPressed: onPressed,
      semanticLabel: semanticLabel,
      shape: _FlowShape.round,
      minHeight: 38,
      fixedWidth: 38,
      hitHeight: 44,
      hitWidth: 44,
      padding: EdgeInsets.zero,
      contentBuilder: (ink, pressed) =>
          _FlowIcon(icon: Icons.add_rounded, size: 21, color: ink, pressed: pressed),
    );
  }
}

/// Multi-select state mark: crimson filled check when selected, hollow
/// beige/blue ring when not. Display only — the row itself is the target.
class BtFlowSelectCheck extends StatelessWidget {
  final bool selected;

  const BtFlowSelectCheck({super.key, required this.selected});

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      selected: selected,
      label: selected ? 'Selected' : 'Not selected',
      child: AnimatedContainer(
        duration: reduceMotion ? Duration.zero : _flowDuration,
        curve: _flowCurve,
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: selected ? null : palette.beige.withValues(alpha: 0.30),
          gradient: selected ? palette.accentGradient : null,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(17),
            topRight: Radius.circular(17),
            bottomRight: Radius.circular(17),
            bottomLeft: Radius.circular(11),
          ),
          border: Border.all(
            color: selected
                ? palette.accent
                : palette.fieldInk.withValues(alpha: 0.45),
            width: 1.4,
          ),
        ),
        child: selected
            ? const Icon(Icons.check_rounded,
                size: 19, color: BtFlowColors.ivory)
            : null,
      ),
    );
  }
}

/// One segment of [BtFlowSegmented].
class BtFlowSegment<T> {
  final T value;
  final String label;
  final IconData? icon;

  const BtFlowSegment({required this.value, required this.label, this.icon});
}

/// Segmented: deep-blue track on the dark sea (beige track on pale),
/// the selected segment taking the opposite pole — beige with
/// deep-blue ink, or deep blue with ivory ink — with a surface
/// transition between states.
class BtFlowSegmented<T> extends StatelessWidget {
  final List<BtFlowSegment<T>> segments;
  final T selected;
  final ValueChanged<T> onChanged;
  final String? semanticLabel;

  const BtFlowSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return Semantics(
      container: true,
      label: semanticLabel,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: palette.segmentTrack,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(26),
            topRight: Radius.circular(26),
            bottomRight: Radius.circular(26),
            bottomLeft: Radius.circular(16),
          ),
          border: Border.all(color: palette.fieldBorder),
        ),
        child: Row(
          children: [
            for (final segment in segments)
              Expanded(
                child: _BtFlowSurface(
                  restGradient: null,
                  restColor: segment.value == selected
                      ? palette.selectedSurface
                      : Colors.transparent,
                  sweepGradient: segment.value == selected
                      ? palette.secondarySweepGradient
                      : LinearGradient(
                          begin: Alignment.bottomRight,
                          end: Alignment.topLeft,
                          colors: [
                            palette.blueCurrent.withValues(alpha: 0.55),
                            palette.blueCurrent.withValues(alpha: 0.10),
                          ],
                        ),
                  bloomColor: palette.blueCurrentBright,
                  restInk: segment.value == selected
                      ? palette.selectedInk
                      : palette.segmentInk,
                  pressedInk: segment.value == selected
                      ? palette.selectedInk
                      : BtFlowColors.ivory,
                  shadowColor:
                      segment.value == selected ? palette.blueDeep : null,
                  onPressed: () => onChanged(segment.value),
                  semanticLabel: segment.label,
                  selected: segment.value == selected,
                  minHeight: 40,
                  hitHeight: 44,
                  hitWidth: 44,
                  expand: true,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  contentBuilder: (ink, pressed) => _pillContent(
                    label: segment.label,
                    ink: ink,
                    pressed: pressed,
                    icon: segment.icon,
                    compact: true,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Choice chip for scrollable segment rows (Library): selected takes
/// the beige/blue pole, unselected sits as a field surface on the sea.
class BtFlowChoiceChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  const BtFlowChoiceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    return _BtFlowSurface(
      restGradient: selected ? palette.secondaryGradient : null,
      restColor: selected ? null : palette.fieldSurface,
      sweepGradient: selected
          ? palette.secondarySweepGradient
          : palette.primarySweepGradient,
      bloomColor: palette.blueCurrentBright,
      // Selected chip is the beige surface in both modes, so its ink
      // is always the deep blue of the beige pair.
      restInk: selected ? palette.secondaryInk : palette.fieldInk,
      pressedInk: selected ? palette.secondaryInk : BtFlowColors.ivory,
      borderColor: selected
          ? palette.beigeDeep.withValues(alpha: 0.7)
          : palette.fieldBorder,
      shadowColor: selected ? palette.blueDeep : null,
      onPressed: onTap,
      semanticLabel: label,
      selected: selected,
      minHeight: 38,
      hitHeight: 44,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
      contentBuilder: (ink, pressed) => _pillContent(
        label: label,
        ink: ink,
        pressed: pressed,
        icon: icon,
        compact: true,
      ),
    );
  }
}

/// Toggle: the kit glide on a real Material [Switch] — ivory thumb,
/// blue-current track when on, quiet field when off. Keeping the
/// Switch itself preserves platform semantics and test finders;
/// [switchKey] lands on the Switch.
class BtFlowToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;
  final Key? switchKey;

  const BtFlowToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
    this.switchKey,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    final toggle = Switch(
      key: switchKey,
      value: value,
      onChanged: onChanged,
      thumbColor: const WidgetStatePropertyAll(BtFlowColors.ivory),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.toggleOnTrack
            : BtFlowColors.crimson,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: WidgetStatePropertyAll(
          palette.blueCurrent.withValues(alpha: 0.25)),
      materialTapTargetSize: MaterialTapTargetSize.padded,
    );
    if (semanticLabel == null) return toggle;
    return Semantics(label: semanticLabel, child: toggle);
  }
}

/// One entry of [BtFlowMenuButton].
class BtFlowMenuItem<T> {
  final T value;
  final String label;
  final IconData? icon;

  const BtFlowMenuItem({required this.value, required this.label, this.icon});
}

/// Menu: Flow round trigger (field surface, press morph via Listener
/// so the popup still owns the tap) opening a Flow-surfaced menu —
/// deep-sea canvas, ivory Inter items, organic corners.
class BtFlowMenuButton<T> extends StatefulWidget {
  final List<BtFlowMenuItem<T>> items;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final IconData icon;
  final double size;

  const BtFlowMenuButton({
    super.key,
    required this.items,
    required this.onSelected,
    this.tooltip = 'More',
    this.icon = Icons.more_horiz_rounded,
    this.size = 46,
  });

  @override
  State<BtFlowMenuButton<T>> createState() => _BtFlowMenuButtonState<T>();
}

class _BtFlowMenuButtonState<T> extends State<BtFlowMenuButton<T>>
    with _FlowPress<BtFlowMenuButton<T>> {
  @override
  Widget build(BuildContext context) {
    final palette = BtFlowPalette.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion ? Duration.zero : _flowDuration;
    final radius = _flowRadius(_FlowShape.round, widget.size, pressed);
    return pressListener(
      enabled: true,
      child: PopupMenuButton<T>(
        tooltip: widget.tooltip,
        color: palette.canvas,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(22),
            topRight: Radius.circular(22),
            bottomRight: Radius.circular(22),
            bottomLeft: Radius.circular(12),
          ),
          side: BorderSide(color: palette.border),
        ),
        onSelected: widget.onSelected,
        itemBuilder: (_) => [
          for (final item in widget.items)
            PopupMenuItem<T>(
              value: item.value,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.icon != null) ...[
                    Icon(item.icon, size: 18, color: palette.ink),
                    const SizedBox(width: 10),
                  ],
                  Text(
                    item.label,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.ink,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Semantics(
          button: true,
          label: widget.tooltip,
          child: AnimatedScale(
            scale: pressed && !reduceMotion ? 0.94 : 1.0,
            duration: duration,
            curve: _flowCurve,
            child: AnimatedContainer(
              duration: duration,
              curve: _flowCurve,
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: palette.fieldSurface,
                borderRadius: radius,
                border: Border.all(color: palette.fieldBorder),
                boxShadow: [
                  BoxShadow(
                    color: palette.blueDeep.withValues(alpha: 0.32),
                    blurRadius: 16,
                    offset: const Offset(0, 9),
                  ),
                ],
              ),
              child: Icon(widget.icon, size: 20, color: palette.fieldInk),
            ),
          ),
        ),
      ),
    );
  }
}
