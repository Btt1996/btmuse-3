import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:btmu/app/theme/btt_theme.dart';

class BttLogoMark extends StatelessWidget {
  final double size;
  final bool rounded;

  const BttLogoMark({
    super.key,
    this.size = 40,
    this.rounded = true,
  });

  @override
  Widget build(BuildContext context) {
    final child = Image.asset(
      // 4.2 audit: app_logo.png was byte-identical to btmus_icon.png —
      // one copy in assets now, not two.
      'assets/images/btmus_icon.png',
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        width: size,
        height: size,
        color: BttColors.bgElevated,
        alignment: Alignment.center,
        child: Icon(
          Icons.music_note_rounded,
          color: BttColors.accentViolet,
          size: size * 0.55,
        ),
      ),
    );
    if (!rounded) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: child,
    );
  }
}

/// Ahmed item 13 (2026-12-25): the plus button (library add-to-playlist,
/// playlist create) is a BT oil button, MOSTLY WHITE, with NO
/// animation. Static paint only: an ivory body with soft blue and
/// crimson oil bodies blurred at the edges (the sidebar-bubble
/// technique, frozen), and the plus drawn in deep-sea ink — white is
/// dominant, so the symbol takes the dark colour (dominant rule).
/// With [label] it becomes a pill carrying the same oil + plus.
class BtOilPlusButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String semanticLabel;
  final String? label;
  final double size;

  const BtOilPlusButton({
    super.key,
    required this.onPressed,
    this.semanticLabel = 'Add to playlist',
    this.label,
    this.size = 38,
  });

  @override
  Widget build(BuildContext context) {
    final pill = label != null;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label ?? semanticLabel,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            width: pill ? null : size,
            height: pill ? 44 : size,
            child: CustomPaint(
              painter: const _BtOilWhitePainter(),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: pill ? 16 : 0),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CustomPaint(
                      size: Size(size * 0.46, size * 0.46),
                      painter: const _BtPlusPainter(
                        color: Color(0xFF052138),
                      ),
                    ),
                    if (pill) ...[
                      const SizedBox(width: 8),
                      Text(
                        label!,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF052138),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Frozen oil: ivory dominant, soft blue top-left, crimson low-right,
/// deep blue whisper at the bottom. Blurred bodies, no motion, ever.
class _BtOilWhitePainter extends CustomPainter {
  const _BtOilWhitePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(size.height / 2),
    );
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(rect, Paint()..color = const Color(0xFFFAF9F5));
    void body(Offset c, double r, Color color, double blur) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..color = color
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur),
      );
    }

    final h = size.height;
    body(Offset(size.width * 0.08, h * 0.05), h * 0.55,
        const Color(0xFF7FB6D9).withValues(alpha: 0.75), h * 0.28);
    body(Offset(size.width * 0.96, h * 0.95), h * 0.5,
        const Color(0xFFB23A52).withValues(alpha: 0.65), h * 0.28);
    body(Offset(size.width * 0.55, h * 1.15), h * 0.55,
        const Color(0xFF0E5478).withValues(alpha: 0.45), h * 0.3);
    canvas.restore();
    canvas.drawRRect(
      rrect.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF052138).withValues(alpha: 0.18),
    );
  }

  @override
  bool shouldRepaint(_BtOilWhitePainter old) => false;
}

/// The plus itself, drawn (never a glyph): two rounded bars.
class _BtPlusPainter extends CustomPainter {
  final Color color;
  const _BtPlusPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.max(2.4, size.width * 0.16)
      ..strokeCap = StrokeCap.round;
    final c = size.center(Offset.zero);
    final arm = size.width * 0.42;
    canvas.drawLine(Offset(c.dx - arm, c.dy), Offset(c.dx + arm, c.dy), paint);
    canvas.drawLine(Offset(c.dx, c.dy - arm), Offset(c.dx, c.dy + arm), paint);
  }

  @override
  bool shouldRepaint(_BtPlusPainter old) => old.color != color;
}
