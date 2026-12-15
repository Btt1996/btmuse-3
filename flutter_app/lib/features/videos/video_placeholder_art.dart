import 'package:flutter/material.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/features/player/sharbon_cursor.dart';

/// Placeholder art for a video row (Btmus 3.1 mockup 06): a quiet
/// night panel — moon, rings, a few stars, a hill line, Sharbon —
/// drawn from theme tokens, so Signature, Mono and Aurora all stay
/// themselves. There are no thumbnails in 3.1 (the official
/// `video_player` plugin has none, and a thumbnail plugin is not a
/// small-update dependency); this panel never pretends to be a frame
/// from the video. [seed] (the video id) only nudges the moon and
/// stars so rows are not clones of each other.
class VideoPlaceholderArt extends StatelessWidget {
  final String seed;
  final bool showPlayGlyph;
  final double borderRadius;

  const VideoPlaceholderArt({
    super.key,
    required this.seed,
    this.showPlayGlyph = true,
    this.borderRadius = 14,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: BttColors.borderSubtle),
          borderRadius: BorderRadius.circular(borderRadius),
        ),
        child: CustomPaint(
          painter: _VideoNightPainter(
            seed: seed,
            showPlayGlyph: showPlayGlyph,
            skyTop: BttColors.bgCardHighlight,
            skyBottom: BttColors.bgElevated,
            ivory: BttColors.textPrimary,
            muted: BttColors.textMuted,
            ring: BttColors.borderStrong,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _VideoNightPainter extends CustomPainter {
  final String seed;
  final bool showPlayGlyph;
  final Color skyTop;
  final Color skyBottom;
  final Color ivory;
  final Color muted;
  final Color ring;

  const _VideoNightPainter({
    required this.seed,
    required this.showPlayGlyph,
    required this.skyTop,
    required this.skyBottom,
    required this.ivory,
    required this.muted,
    required this.ring,
  });

  /// Small stable hash, so a video keeps its sky between builds.
  int get _hash {
    var h = 0;
    for (final unit in seed.codeUnits) {
      h = (h * 31 + unit) & 0x7fffffff;
    }
    return h;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [skyTop, skyBottom],
        ).createShader(rect),
    );

    final h = _hash;
    // Stars: fixed count, seeded positions, kept off the hill.
    final starPaint = Paint()..color = ivory.withValues(alpha: 0.55);
    for (var i = 0; i < 7; i++) {
      final x = ((h >> (i * 3)) % 89 + 6) / 100 * size.width;
      final y = ((h >> (i * 2 + 5)) % 47 + 8) / 100 * size.height;
      canvas.drawCircle(Offset(x, y), i.isEven ? 1.1 : 0.8, starPaint);
    }

    // Moon with two quiet rings, nudged by the seed.
    final moonCenter = Offset(
      size.width * (0.74 + (h % 9) / 100),
      size.height * (0.28 + (h % 5) / 100),
    );
    final moonRadius = size.height * 0.13;
    final ringPaint = Paint()
      ..color = ring
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(moonCenter, moonRadius * 1.55, ringPaint);
    canvas.drawCircle(moonCenter, moonRadius * 2.15, ringPaint);
    canvas.drawCircle(moonCenter, moonRadius, Paint()..color = ivory);

    // Hill line.
    final hillY = size.height * 0.82;
    final hill = Path()
      ..moveTo(0, hillY)
      ..quadraticBezierTo(
        size.width * 0.30,
        size.height * 0.72,
        size.width * 0.55,
        hillY,
      )
      ..quadraticBezierTo(
        size.width * 0.80,
        size.height * 0.90,
        size.width,
        size.height * 0.80,
      );
    canvas.drawPath(
      hill,
      Paint()
        ..color = muted.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    // Sharbon sitting on the hill, only when the panel is tall enough
    // for him to read as a cat rather than a smudge.
    if (size.height >= 90) {
      final cat = size.height * 0.20;
      paintSharbonSilhouette(
        canvas,
        Rect.fromLTWH(size.width * 0.40, hillY - cat + 2, cat, cat),
        outlineColor: ivory.withValues(alpha: 0.45),
        eyeColor: ivory,
      );
    }

    if (showPlayGlyph) {
      final center = Offset(size.width * 0.42, size.height * 0.48);
      final glyph = size.height * 0.11;
      final play = Path()
        ..moveTo(center.dx - glyph * 0.7, center.dy - glyph)
        ..lineTo(center.dx - glyph * 0.7, center.dy + glyph)
        ..lineTo(center.dx + glyph, center.dy)
        ..close();
      canvas.drawPath(play, Paint()..color = ivory);
    }
  }

  @override
  bool shouldRepaint(covariant _VideoNightPainter oldDelegate) =>
      seed != oldDelegate.seed ||
      showPlayGlyph != oldDelegate.showPlayGlyph ||
      skyTop != oldDelegate.skyTop ||
      skyBottom != oldDelegate.skyBottom ||
      ivory != oldDelegate.ivory ||
      muted != oldDelegate.muted ||
      ring != oldDelegate.ring;
}
