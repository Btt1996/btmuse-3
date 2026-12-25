// Scroll-linked list item animation (Ahmed, 2026-12-25).
//
// Elements travel WITH the scroll: as an item moves away from the
// viewport centre (scrolling down or up) it gently scales down,
// fades and lags a few pixels; at centre it is full size/opacity.
// Transform + opacity only, child passed through unrebuilt, each
// item repaint-isolated — visible items only, so XS Max stays soft.
// No blur, no layout work per frame.
import 'dart:math' as math;

import 'package:flutter/material.dart';

class ScrollLinkedItem extends StatefulWidget {
  final Widget child;

  /// 0 = off, 1 = default strength.
  final double strength;

  const ScrollLinkedItem({super.key, required this.child, this.strength = 1});

  @override
  State<ScrollLinkedItem> createState() => _ScrollLinkedItemState();
}

class _ScrollLinkedItemState extends State<ScrollLinkedItem> {
  ScrollPosition? _position;
  double _t = 0; // -1 top edge .. 0 centre .. 1 bottom edge
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pos = Scrollable.maybeOf(context)?.position;
    if (pos != _position) {
      _position?.removeListener(_update);
      _position = pos;
      _position?.addListener(_update);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void dispose() {
    _position?.removeListener(_update);
    super.dispose();
  }

  void _update() {
    // Coalesce: scroll listeners can fire several times per frame;
    // one post-frame compute per item per frame is enough (XS Max).
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _compute();
    });
  }

  void _compute() {
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final pos = _position;
    if (pos == null || !pos.hasViewportDimension) return;
    final centerY =
        box.localToGlobal(Offset(box.size.width / 2, box.size.height / 2)).dy;
    final vh = pos.viewportDimension;
    final t = ((centerY - vh / 2) / (vh / 2)).clamp(-1.0, 1.0);
    if ((t - _t).abs() > 0.008) {
      setState(() => _t = t);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _t.abs() * widget.strength;
    final scale = 1 - 0.045 * a;
    final opacity = 1 - 0.28 * math.pow(a, 1.5);
    // Lag opposite travel: items trail the scroll slightly.
    final dy = _t * 7 * widget.strength;
    // Opacity forces a saveLayer per item — the single most expensive
    // part of this effect on A12. Near the viewport centre (most
    // visible items, most of the time) skip it entirely; only edge
    // items pay for the fade. Same for the transforms at rest.
    Widget child = widget.child;
    if (a > 0.03) {
      child = Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
    }
    if (a > 0.005) {
      child = Transform.translate(
        offset: Offset(0, dy),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.center,
          child: child,
        ),
      );
    }
    return RepaintBoundary(child: child);
  }
}
