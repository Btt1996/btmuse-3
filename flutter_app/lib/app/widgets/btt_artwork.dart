// Btmus 3.2 — artwork: the real cover when the file has one, otherwise a
// deterministic abstract cover from the Noir Salon mockups.
//
// Generated covers are seeded by the track id (FNV-1a), so a track always
// wears the same cover on every phone and every launch: one of ten fixed
// jewel palettes, one of six compositions (silk, eclipse, dunes, arches,
// waves, disc). No binary asset, no network, no grey squares. Painting is
// gradients and paths only (no mask blur), each cover sits in its own
// [RepaintBoundary], and real covers decode at display size.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:btmu/app/theme/btt_theme.dart';

/// One jewel palette: deep, mid, colour, glow, light (mockup order).
class BttArtPalette {
  final Color deep;
  final Color mid;
  final Color colour;
  final Color glow;
  final Color light;

  const BttArtPalette(this.deep, this.mid, this.colour, this.glow, this.light);
}

/// The fixed jewel set from the mockups, so generated covers always belong
/// to the same collection.
const bttArtPalettes = <BttArtPalette>[
  // kulthum, violet, amber, teal, cobalt
  BttArtPalette(Color(0xFF24102E), Color(0xFF5B1A4E), Color(0xFFB92B57),
      Color(0xFFD98A2B), Color(0xFFF0D69E)),
  BttArtPalette(Color(0xFF180B33), Color(0xFF4C1D95), Color(0xFF9333EA),
      Color(0xFFEC4899), Color(0xFFE9D5FF)),
  BttArtPalette(Color(0xFF2A1408), Color(0xFF7C2D12), Color(0xFFC2410C),
      Color(0xFFEAB308), Color(0xFFFDE68A)),
  BttArtPalette(Color(0xFF06231F), Color(0xFF115E59), Color(0xFF0D9488),
      Color(0xFFD4A24E), Color(0xFFF0D69E)),
  BttArtPalette(Color(0xFF0A1230), Color(0xFF1E3A8A), Color(0xFF2563EB),
      Color(0xFF9333EA), Color(0xFFBFDBFE)),
  // rose, emerald, copper, plum, night
  BttArtPalette(Color(0xFF2B0A1C), Color(0xFF831843), Color(0xFFDB2777),
      Color(0xFFF59E0B), Color(0xFFFBCFE8)),
  BttArtPalette(Color(0xFF071F14), Color(0xFF14532D), Color(0xFF15803D),
      Color(0xFFC69A58), Color(0xFFE7D8AE)),
  BttArtPalette(Color(0xFF241109), Color(0xFF7C3A1D), Color(0xFFB45309),
      Color(0xFF7C3AED), Color(0xFFF0D69E)),
  BttArtPalette(Color(0xFF1D0B2E), Color(0xFF581C87), Color(0xFFBE185D),
      Color(0xFFD98A2B), Color(0xFFF5D0FE)),
  BttArtPalette(Color(0xFF0B1026), Color(0xFF312E81), Color(0xFF6D28D9),
      Color(0xFFDB2777), Color(0xFFE0E7FF)),
];

enum BttArtVariant { silk, eclipse, dunes, arches, waves, disc }

/// The deterministic style for a seed (a track id). Same seed, same cover,
/// everywhere — the hash is FNV-1a, never [String.hashCode] (which is not
/// stable across runs).
class BttArtworkStyle {
  final int paletteIndex;
  final BttArtVariant variant;

  const BttArtworkStyle(this.paletteIndex, this.variant);

  BttArtPalette get palette => bttArtPalettes[paletteIndex];

  factory BttArtworkStyle.forSeed(String? seed) {
    final text = (seed == null || seed.isEmpty) ? 'btmus' : seed;
    var hash = 0x811C9DC5;
    for (final unit in text.codeUnits) {
      hash ^= unit & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
      hash ^= (unit >> 8) & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return BttArtworkStyle(
      hash % bttArtPalettes.length,
      BttArtVariant.values[(hash >> 11) % BttArtVariant.values.length],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BttArtworkStyle &&
      other.paletteIndex == paletteIndex &&
      other.variant == variant;

  @override
  int get hashCode => Object.hash(paletteIndex, variant);
}

class BttArtwork extends StatelessWidget {
  final String? artworkPath;
  final String? artworkUrl;

  /// Track id: seeds the generated cover when no real cover exists.
  final String? seed;
  final double size;

  /// Non-square covers (the Home hero). Default to [size].
  final double? width;
  final double? height;
  final double radius;

  const BttArtwork({
    super.key,
    this.artworkPath,
    this.artworkUrl,
    this.seed,
    this.size = 52,
    this.width,
    this.height,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final w = width ?? size;
    final h = height ?? size;
    // Decode real covers at display size, never full resolution in a list.
    final cacheWidth =
        (w * MediaQuery.devicePixelRatioOf(context)).round().clamp(32, 1200);

    Widget generated() => RepaintBoundary(
          child: CustomPaint(
            size: Size(w, h),
            painter: BttArtworkPainter(
              BttArtworkStyle.forSeed(seed ?? artworkPath ?? artworkUrl),
            ),
          ),
        );

    Widget inner;
    if (artworkPath != null && artworkPath!.isNotEmpty) {
      inner = Image.file(
        File(artworkPath!),
        width: w,
        height: h,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        errorBuilder: (_, __, ___) => generated(),
      );
    } else if (artworkUrl != null && artworkUrl!.startsWith('http')) {
      inner = Image.network(
        artworkUrl!,
        width: w,
        height: h,
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        errorBuilder: (_, __, ___) => generated(),
      );
    } else {
      inner = generated();
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: w,
        height: h,
        color: BttColors.bgElevated,
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border:
              Border.all(color: BttColors.borderSubtle.withValues(alpha: 0.9)),
        ),
        child: inner,
      ),
    );
  }
}

/// The Player's room: the artwork's own colours behind it. A real cover is
/// decoded tiny (64 px) and blurred once inside a [RepaintBoundary] — never
/// a live full-screen blur of a full-resolution image; a generated cover
/// lends its palette to a gradient instead. A dark fall keeps ivory text
/// readable at the bottom either way.
class BttArtworkRoom extends StatelessWidget {
  final String? artworkPath;
  final String? artworkUrl;
  final String? seed;

  const BttArtworkRoom({
    super.key,
    this.artworkPath,
    this.artworkUrl,
    this.seed,
  });

  @override
  Widget build(BuildContext context) {
    final palette = BttArtworkStyle.forSeed(seed).palette;
    Widget gradientRoom() => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                palette.mid.withValues(alpha: 0.9),
                palette.deep,
                BttColors.bgObsidian,
              ],
              stops: const [0, 0.45, 0.82],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.75, -0.8),
                radius: 0.9,
                colors: [
                  palette.colour.withValues(alpha: 0.55),
                  palette.colour.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        );

    Widget? cover;
    if (artworkPath != null && artworkPath!.isNotEmpty) {
      cover = Image.file(
        File(artworkPath!),
        fit: BoxFit.cover,
        cacheWidth: 64,
        errorBuilder: (_, __, ___) => gradientRoom(),
      );
    } else if (artworkUrl != null && artworkUrl!.startsWith('http')) {
      cover = Image.network(
        artworkUrl!,
        fit: BoxFit.cover,
        cacheWidth: 64,
        errorBuilder: (_, __, ___) => gradientRoom(),
      );
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover != null)
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: cover,
            )
          else
            gradientRoom(),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  BttColors.bgObsidian.withValues(alpha: 0.28),
                  BttColors.bgObsidian.withValues(alpha: 0.62),
                  BttColors.bgObsidian,
                ],
                stops: const [0, 0.52, 0.86],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints one generated cover in a 400x400 composition, centre-cropped
/// (the mockups' `slice`), so thumbs and the wide hero share one drawing.
class BttArtworkPainter extends CustomPainter {
  final BttArtworkStyle style;

  const BttArtworkPainter(this.style);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = style.palette;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final scale = math.max(size.width, size.height) / 400;
    canvas.translate(
      (size.width - 400 * scale) / 2,
      (size.height - 400 * scale) / 2,
    );
    canvas.scale(scale);

    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 400, 400),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [p.mid, p.deep, const Color(0xFF0A0612)],
          stops: const [0, 0.55, 1],
        ).createShader(const Rect.fromLTWH(0, 0, 400, 400)),
    );

    switch (style.variant) {
      case BttArtVariant.silk:
        _silk(canvas, p);
      case BttArtVariant.eclipse:
        _eclipse(canvas, p);
      case BttArtVariant.dunes:
        _dunes(canvas, p);
      case BttArtVariant.arches:
        _arches(canvas, p);
      case BttArtVariant.waves:
        _waves(canvas, p);
      case BttArtVariant.disc:
        _disc(canvas, p);
    }

    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 400, 400),
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.16),
          radius: 0.92,
          colors: [Color(0x00000000), Color(0x6B000000)],
          stops: [0.58, 1],
        ).createShader(const Rect.fromLTWH(0, 0, 400, 400)),
    );
    canvas.restore();
  }

  /// A soft colour field: radial gradient, not a mask blur (cheap on a
  /// low-end phone, same silk).
  void _field(Canvas c, Offset centre, double rx, double ry, Color colour,
      [double alpha = 1]) {
    final rect = Rect.fromCenter(center: centre, width: rx * 2, height: ry * 2);
    c.drawOval(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colour.withValues(alpha: alpha),
            colour.withValues(alpha: 0),
          ],
          stops: const [0.1, 1],
        ).createShader(rect),
    );
  }

  void _goldDisc(Canvas c, BttArtPalette p, Offset centre, double r) {
    final rect = Rect.fromCircle(center: centre, radius: r);
    c.drawCircle(
      centre,
      r,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.32, -0.44),
          radius: 1.05,
          colors: [const Color(0xFFFFF0C2), p.light, p.glow, p.colour],
          stops: const [0, 0.38, 0.74, 1],
        ).createShader(rect),
    );
  }

  Paint _line(Color colour, double width, [double alpha = 1]) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..color = colour.withValues(alpha: alpha);

  void _ring(Canvas c, Offset centre, double r, Color colour, double w,
          double a) =>
      c.drawCircle(centre, r, _line(colour, w, a));

  Path _silkPath(double dy) => Path()
    ..moveTo(-30, 300 + dy)
    ..cubicTo(90, 190 + dy, 150, 360 + dy, 260, 250 + dy)
    ..cubicTo(330, 180 + dy, 400, 120 + dy, 450, 180 + dy);

  void _silk(Canvas c, BttArtPalette p) {
    _field(c, const Offset(70, 60), 210, 150, p.mid);
    _field(c, const Offset(350, 120), 190, 170, p.colour);
    _field(c, const Offset(180, 340), 240, 150, p.glow, 0.85);
    _field(c, const Offset(390, 390), 170, 140, p.deep);
    c.drawPath(_silkPath(0), _line(p.light, 2.2, 0.75));
    c.drawPath(_silkPath(30), _line(p.light, 1.1, 0.45));
    c.drawPath(_silkPath(-32), _line(Colors.white, 1, 0.35));
    _goldDisc(c, p, const Offset(318, 92), 46);
    _ring(c, const Offset(318, 92), 63, p.light, 1.2, 0.7);
    _ring(c, const Offset(318, 92), 78, p.light, 0.7, 0.35);
  }

  void _eclipse(Canvas c, BttArtPalette p) {
    _field(c, const Offset(330, 40), 220, 160, p.colour);
    _field(c, const Offset(40, 360), 210, 160, p.mid);
    for (final (i, r) in const [150.0, 128.0, 106.0].indexed) {
      _ring(c, const Offset(200, 196), r, p.light, i == 0 ? 1.4 : 0.8,
          0.65 - i * 0.16);
    }
    _goldDisc(c, p, const Offset(200, 196), 88);
    c.drawCircle(const Offset(238, 172), 80,
        Paint()..color = p.deep.withValues(alpha: 0.94));
    final hill = Path()
      ..moveTo(0, 400)
      ..lineTo(0, 336)
      ..cubicTo(110, 300, 180, 350, 260, 322)
      ..cubicTo(330, 298, 370, 292, 400, 306)
      ..lineTo(400, 400)
      ..close();
    c.drawPath(hill, Paint()..color = p.deep.withValues(alpha: 0.9));
    for (final q in const [
      Offset(52, 70),
      Offset(92, 128),
      Offset(340, 300),
      Offset(364, 86),
      Offset(44, 210),
      Offset(322, 44),
    ]) {
      c.drawCircle(q, 2.2, Paint()..color = p.light);
    }
  }

  void _dunes(Canvas c, BttArtPalette p) {
    _field(c, const Offset(200, 30), 260, 150, p.colour);
    _goldDisc(c, p, const Offset(200, 158), 74);
    _ring(c, const Offset(200, 158), 94, p.light, 1.1, 0.55);
    Path dune(double y, double lift) => Path()
      ..moveTo(0, y)
      ..cubicTo(90, y - lift, 170, y + 24, 255, y - 22)
      ..cubicTo(320, y - 52, 365, y - 58, 400, y - 38);
    c.drawPath(
        dune(262, 56)
          ..lineTo(400, 400)
          ..lineTo(0, 400)
          ..close(),
        Paint()..color = p.mid);
    c.drawPath(
        dune(310, 58)
          ..lineTo(400, 400)
          ..lineTo(0, 400)
          ..close(),
        Paint()..color = p.deep.withValues(alpha: 0.94));
    c.drawPath(dune(262, 56), _line(p.light, 2));
    c.drawPath(dune(310, 58), _line(p.light, 1.2, 0.7));
  }

  void _arches(Canvas c, BttArtPalette p) {
    _field(c, const Offset(360, 360), 200, 160, p.colour);
    _field(c, const Offset(30, 40), 180, 140, p.mid);
    Path arch(double x, double top, double w) => Path()
      ..moveTo(x, 400)
      ..lineTo(x, top + w / 2)
      ..arcToPoint(Offset(x + w, top + w / 2), radius: Radius.circular(w / 2))
      ..lineTo(x + w, 400)
      ..close();
    c.drawPath(arch(78, 118, 144), Paint()..color = p.mid);
    c.drawPath(
      arch(112, 150, 104),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [p.light, p.glow, p.colour],
        ).createShader(const Rect.fromLTWH(112, 150, 104, 250)),
    );
    c.drawPath(arch(146, 184, 64), Paint()..color = p.deep);
    _goldDisc(c, p, const Offset(306, 112), 52);
    c.drawRect(const Rect.fromLTWH(238, 342, 162, 58),
        Paint()..color = p.deep.withValues(alpha: 0.85));
    c.drawLine(
        const Offset(238, 342), const Offset(400, 342), _line(p.light, 2));
  }

  void _waves(Canvas c, BttArtPalette p) {
    _field(c, const Offset(60, 380), 220, 170, p.colour);
    _field(c, const Offset(370, 30), 200, 150, p.mid);
    for (var i = 0; i < 8; i++) {
      final y = 92.0 + i * 38;
      final path = Path()
        ..moveTo(-20, y)
        ..cubicTo(80, y - 50, 140, y + 50, 230, y)
        ..cubicTo(300, y - 38, 370, y - 50, 430, y);
      c.drawPath(
        path,
        _line(i % 3 == 0 ? Colors.white : p.light, i == 3 ? 3 : 1.3,
            0.28 + (i % 4) * 0.15),
      );
    }
    _goldDisc(c, p, const Offset(310, 96), 38);
  }

  void _disc(Canvas c, BttArtPalette p) {
    _field(c, const Offset(380, 380), 210, 170, p.colour);
    _field(c, const Offset(20, 20), 190, 150, p.glow, 0.8);
    for (final (i, r) in const [168.0, 146.0, 124.0, 102.0, 80.0].indexed) {
      _ring(c, const Offset(200, 200), r, p.light, i == 0 ? 1.8 : 1,
          0.8 - i * 0.12);
    }
    _goldDisc(c, p, const Offset(200, 200), 62);
    c.drawCircle(const Offset(200, 200), 13, Paint()..color = p.deep);
    final tick = _line(p.light, 2);
    c.drawLine(const Offset(200, 32), const Offset(200, 54), tick);
    c.drawLine(const Offset(200, 346), const Offset(200, 368), tick);
    c.drawLine(const Offset(32, 200), const Offset(54, 200), tick);
    c.drawLine(const Offset(346, 200), const Offset(368, 200), tick);
  }

  @override
  bool shouldRepaint(BttArtworkPainter old) => old.style != style;
}
