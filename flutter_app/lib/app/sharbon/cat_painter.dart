import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cat_vector.dart';

/// Renderer for the BT Dive vector cat — port of CatDraw.DrawCat
/// (tail tapered behind body, far/near legs merged into silhouette,
/// smooth closed Catmull-Rom body, neck/head/ears, almond eyes,
/// nose, paw pads). The glass bubble, pale background and rim are
/// BT Dive only and deliberately not ported: in Btmus Charbon is
/// free over the btbg55 sea, no bubble, no circle. Only a soft
/// ground shadow (Dive's) so he sits on the sea.
class CatPainter extends CustomPainter {
  final CatVectorPose pose;

  /// Mirror horizontally (facing left). Smoothly animated by caller
  /// through 0 for a turn; sign flips the drawing.
  final double flip;

  /// Whole-body rotation (hanging from the top), radians.
  final double rotation;

  const CatPainter(this.pose, {this.flip = 1, this.rotation = 0});

  static const Color ink = Color.fromARGB(255, 24, 22, 21);
  static const Color inkFar = Color.fromARGB(255, 43, 40, 38);

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 112.0;
    canvas.save();
    // Ground shadow, Dive geometry (not a containing circle).
    if (rotation == 0) {
      final shadow = Paint()..color = const Color.fromARGB(42, 90, 80, 70);
      canvas.drawOval(
          Rect.fromLTWH(size.width * 0.24, size.height * 0.845,
              size.width * 0.56, size.height * 0.06),
          shadow);
    }
    // Centre, mirror/rotate around the cat's middle, then draw in
    // Dive's 112-unit space anchored bottom-centre.
    canvas.translate(size.width / 2, size.height / 2);
    if (rotation != 0) canvas.rotate(rotation);
    canvas.scale(flip, 1);
    canvas.translate(-size.width / 2, -size.height / 2);
    _drawCat(canvas, k);
    canvas.restore();
  }

  Offset _p(Offset p, double k) => Offset(p.dx * k, p.dy * k);

  /// Catmull-Rom sample, then round-cap segments of shrinking width.
  void _tapered(Canvas g, List<Offset> points, double w0, double w1, Color col,
      double k) {
    final pts = <Offset>[];
    final ext = [points.first, ...points, points.last];
    for (var i = 0; i < ext.length - 3; i++) {
      final p0 = ext[i], p1 = ext[i + 1], p2 = ext[i + 2], p3 = ext[i + 3];
      for (var j = 0; j < 8; j++) {
        final u = j / 8.0, u2 = u * u, u3 = u2 * u;
        pts.add(Offset(
          0.5 *
              (2 * p1.dx +
                  (-p0.dx + p2.dx) * u +
                  (2 * p0.dx - 5 * p1.dx + 4 * p2.dx - p3.dx) * u2 +
                  (-p0.dx + 3 * p1.dx - 3 * p2.dx + p3.dx) * u3),
          0.5 *
              (2 * p1.dy +
                  (-p0.dy + p2.dy) * u +
                  (2 * p0.dy - 5 * p1.dy + 4 * p2.dy - p3.dy) * u2 +
                  (-p0.dy + 3 * p1.dy - 3 * p2.dy + p3.dy) * u3),
        ));
      }
    }
    pts.add(points.last);
    for (var i = 0; i < pts.length - 1; i++) {
      final u = i / math.max(1, pts.length - 2);
      final w = (w0 + (w1 - w0) * u) * k;
      final pen = Paint()
        ..color = col
        ..strokeWidth = math.max(1.0, w)
        ..strokeCap = StrokeCap.round;
      g.drawLine(_p(pts[i], k), _p(pts[i + 1], k), pen);
    }
  }

  void _ellipse(
          Canvas g, double x, double y, double w, double h, Paint paint) =>
      g.drawOval(Rect.fromLTWH(x, y, w, h), paint);

  void _polygon(Canvas g, List<Offset> points, Paint paint) {
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    path.close();
    g.drawPath(path, paint);
  }

  void _drawCat(Canvas g, double k) {
    final inkPaint = Paint()..color = ink;
    // Tail behind body.
    _tapered(g, pose.tail, pose.tailW * 1.15, pose.tailW * 0.55, ink, k);
    // Far legs, near legs (front-sit hind legs merge into the base).
    for (final idx in [1, 3, 0, 2]) {
      if (pose.front > 0.5 && (idx == 2 || idx == 3)) continue;
      final leg = pose.legs[idx];
      final col = (idx == 1 || idx == 3) ? inkFar : ink;
      _tapered(
          g, [leg.hip, leg.knee, leg.foot], leg.w * 1.25, leg.w * 0.72, col, k);
      _ellipse(g, (leg.foot.dx - 4.2) * k, (leg.foot.dy - 2.2) * k, 8.8 * k,
          3.8 * k, Paint()..color = col);
    }
    // Body: smooth closed Catmull-Rom outline (GDI tension 0.55).
    final body = pose.body;
    final path = Path();
    const f = 0.55 / 3;
    for (var i = 0; i < body.length; i++) {
      final p0 = body[(i - 1 + body.length) % body.length];
      final p1 = body[i];
      final p2 = body[(i + 1) % body.length];
      final p3 = body[(i + 2) % body.length];
      final c1 =
          Offset(p1.dx + (p2.dx - p0.dx) * f, p1.dy + (p2.dy - p0.dy) * f);
      final c2 =
          Offset(p2.dx - (p3.dx - p1.dx) * f, p2.dy - (p3.dy - p1.dy) * f);
      if (i == 0) path.moveTo(p1.dx * k, p1.dy * k);
      path.cubicTo(
          c1.dx * k, c1.dy * k, c2.dx * k, c2.dy * k, p2.dx * k, p2.dy * k);
    }
    path.close();
    g.drawPath(path, inkPaint);
    if (pose.front > 0.5) {
      // Forelegs merged into the silhouette: slim tapered shapes,
      // one faint separation line, hind paws at the base.
      for (final idx in [0, 1]) {
        final leg = pose.legs[idx];
        _tapered(g, [leg.hip, leg.knee, leg.foot], leg.w * 1.05, leg.w * 0.8,
            ink, k);
        final pen = Paint()
          ..color = const Color.fromARGB(110, 92, 86, 82)
          ..strokeWidth = math.max(1.0, 0.55 * k);
        g.drawLine(_p(leg.hip, k), _p(leg.knee, k), pen);
        g.drawLine(_p(leg.knee, k),
            Offset(leg.foot.dx * k, (leg.foot.dy - 2) * k), pen);
        _ellipse(g, (leg.foot.dx - 4.0) * k, (leg.foot.dy - 2.4) * k, 8.4 * k,
            3.8 * k, inkPaint);
      }
      for (final idx in [2, 3]) {
        final foot = pose.legs[idx].foot;
        _ellipse(g, (foot.dx - 5.2) * k, (foot.dy - 3.0) * k, 10.6 * k, 4.6 * k,
            inkPaint);
      }
    }
    // Neck, head, ears (ears last so they read against the sea).
    final hx = pose.head[0],
        hy = pose.head[1],
        rx = pose.head[2],
        ry = pose.head[3],
        tilt = pose.head[4];
    final lean = pose.front > 0.5 ? 0.0 : -rx * 0.55;
    _polygon(
        g,
        [
          Offset((hx - rx * 0.72) * k, (hy + ry * 0.1) * k),
          Offset((hx + rx * 0.72) * k, (hy + ry * 0.1) * k),
          Offset((hx + lean + rx * 0.62) * k, (hy + ry * 2.0) * k),
          Offset((hx + lean - rx * 0.85) * k, (hy + ry * 2.0) * k),
        ],
        inkPaint);
    g.save();
    g.translate(hx * k, hy * k);
    g.rotate(tilt * math.pi / 180);
    g.translate(-hx * k, -hy * k);
    _ellipse(g, (hx - rx) * k, (hy - ry) * k, 2 * rx * k, 2 * ry * k, inkPaint);
    final mx = hx + (pose.front < 0.5 ? rx * 0.45 : 0);
    _ellipse(g, (mx - rx * 0.55) * k, (hy - ry * 0.1) * k, rx * 1.17 * k,
        ry * 1.05 * k, inkPaint);
    for (final (ear, side) in [(pose.earL, -1.0), (pose.earR, 1.0)]) {
      final tx = hx + ear.dx, ty = hy + ear.dy;
      final bx = hx + side * rx * 0.78, by = hy - ry * 0.42;
      final ix = hx + side * rx * 0.10, iy = hy - ry * 0.92;
      _polygon(
          g,
          [
            Offset(bx * k, by * k),
            Offset(((bx + tx) / 2 - side * 1.4) * k, (by + ty) / 2 * k),
            Offset(tx * k, ty * k),
            Offset(((ix + tx) / 2 + side * 0.9) * k, (iy + ty) / 2 * k),
            Offset(ix * k, iy * k),
          ],
          inkPaint);
    }
    g.restore();
    // Eyes: small almond, smooth open; closed is a gentle arc.
    for (final eye in [pose.eyeL, pose.eyeR]) {
      final ex = eye[0], ey = eye[1], open = eye[2], alpha = eye[3];
      if (alpha <= 0.02) continue;
      final a = (255 * alpha).round();
      if (open > 0.25) {
        final h = 1.15 * open;
        _ellipse(g, (ex - 1.8) * k, (ey - h) * k, 3.6 * k, 2 * h * k,
            Paint()..color = Color.fromARGB(a, 250, 247, 240));
        _ellipse(g, (ex - 0.55) * k, (ey - h * 0.8) * k, 1.1 * k, 1.6 * h * k,
            Paint()..color = ink.withAlpha(a));
      } else {
        final pen = Paint()
          ..color = Color.fromARGB(a, 250, 247, 240)
          ..strokeWidth = math.max(1.0, 0.7 * k)
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        g.drawArc(
            Rect.fromLTWH((ex - 2.3) * k, (ey - 1.6) * k, 4.6 * k, 3.4 * k),
            15 * math.pi / 180,
            150 * math.pi / 180,
            false,
            pen);
      }
    }
    if (pose.nose[2] > 0.02) {
      _ellipse(
          g,
          (pose.nose[0] - 1.1) * k,
          (pose.nose[1] - 0.8) * k,
          2.2 * k,
          1.7 * k,
          Paint()
            ..color =
                Color.fromARGB((220 * pose.nose[2]).round(), 146, 92, 92));
    }
    if (pose.pawPad > 0.02) {
      final pad = Paint()
        ..color = Color.fromARGB((255 * pose.pawPad).round(), 196, 120, 110);
      for (final idx in [0, 1]) {
        final foot = pose.legs[idx].foot;
        _ellipse(
            g, (foot.dx - 2.6) * k, (foot.dy - 2.8) * k, 5.2 * k, 4.6 * k, pad);
        for (final dx in [-2.6, 0.0, 2.6]) {
          _ellipse(g, (foot.dx + dx - 1.0) * k, (foot.dy - 5.2) * k, 2.0 * k,
              2.0 * k, pad);
        }
      }
    }
  }

  @override
  bool shouldRepaint(CatPainter old) =>
      old.pose != pose || old.flip != flip || old.rotation != rotation;
}
