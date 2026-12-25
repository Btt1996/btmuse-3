// Btmus 3.2 — BT Sea materials, shared by Home, Library and Player.
//
// The approved mockups, as reusable pieces: a layered plum-black
// atmosphere with one fine deterministic grain, warm glass (gradient +
// gold-tinted border + deep soft shadow — no BackdropFilter, so list
// rows cost no blur), letterspaced eyebrows, the machined ivory disc and
// the brand header. Every colour is a [BttColors] token, so Mono answers
// in silver and Aurora in amber without these widgets knowing.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/app/widgets/cover_wash.dart';
import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/widgets/btt_logo_mark.dart';

/// Warm glass: tinted gradient, 1 px gold-tinted border, deep soft
/// coloured shadow. Gradients only — real blur is a budget spent on the
/// floating bar alone.
BoxDecoration btGlassDecoration({double radius = 22, bool shadow = true}) {
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        BttColors.bgCardHighlight.withValues(alpha: 0.82),
        BttColors.bgElevated.withValues(alpha: 0.88),
        BttColors.bgObsidian.withValues(alpha: 0.72),
      ],
      stops: const [0, 0.48, 1],
    ),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: BttColors.borderStrong.withValues(alpha: 0.72)),
    boxShadow: shadow
        ? const [
            BoxShadow(
              color: Color(0x5207030E),
              blurRadius: 30,
              offset: Offset(0, 16),
            ),
          ]
        : null,
  );
}

/// Multi-stop champagne metal — bright crown, dark foot, never flat.
RadialGradient btDiscGradient() => RadialGradient(
      center: const Alignment(-0.4, -0.55),
      radius: 1.15,
      colors: [
        BttColors.goldBright,
        BttColors.gold,
        BttColors.goldDeep,
        Color.lerp(BttColors.goldDeep, Colors.black, 0.32)!,
      ],
      stops: const [0, 0.38, 0.74, 1],
    );

/// The salon atmosphere: plum-black gradient, silk and violet glows, a
/// breath of gold light from the top, and one static grain overlay.
/// Fixed behind the scrollable; the grain sits in its own
/// [RepaintBoundary] and never repaints.
class SeaBackground extends ConsumerWidget {
  final Widget child;
  const SeaBackground({super.key, required this.child});

  // The living sea is in the shell; this adds the cover's colour over it.
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.watch(audioHandlerProvider);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: StreamBuilder<Track?>(
            stream: handler.currentTrackStream,
            initialData: handler.currentTrack,
            builder: (_, snap) =>
                RepaintBoundary(child: CoverWash(track: snap.data)),
          ),
        ),
        child,
      ],
    );
  }
}

/// One fine deterministic grain. A seeded LCG lays the same specks every
/// launch (no binary noise asset, no per-frame noise); the count is
/// capped, the overlay never repaints, and it is pointer-transparent.
class SeaGrainPainter extends CustomPainter {
  final Color color;

  const SeaGrainPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    var state = 0xB7715EED;
    int next() {
      // Numerical Recipes LCG; deterministic across launches/platforms.
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      return state;
    }

    final count = (size.width * size.height / 850).round().clamp(240, 1100);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final x = (next() % 10000) / 10000 * size.width;
      final y = (next() % 10000) / 10000 * size.height;
      final a = 0.015 + (next() % 100) / 100 * 0.035;
      paint.color = (i.isEven ? color : Colors.black).withValues(alpha: a);
      canvas.drawCircle(Offset(x, y), 0.55, paint);
    }
  }

  @override
  bool shouldRepaint(SeaGrainPainter old) => old.color != color;
}

/// Letterspaced uppercase engraving — the detail that reads expensive.
class BtEyebrow extends StatelessWidget {
  final String text;
  final Color? color;

  const BtEyebrow(this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: color ?? BttColors.gold.withValues(alpha: 0.9),
            fontSize: 10,
            fontWeight: FontWeight.w600,
            letterSpacing: 2.8,
          ),
    );
  }
}

/// Serif section heading with an optional quiet eyebrow/action on the right.
class BtSectionHeading extends StatelessWidget {
  final String title;
  final Widget? trailing;

  const BtSectionHeading(this.title, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context)
                .textTheme
                .headlineMedium
                ?.copyWith(fontSize: 23),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// A glass circle button (header search/settings, player close).
class BtIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool gold;

  const BtIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.gold = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            width: 48,
            height: 48,
            margin: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  BttColors.glassSurface.withValues(alpha: 0.16),
                  BttColors.bgElevated.withValues(alpha: 0.55),
                ],
              ),
              border: Border.all(
                  color: BttColors.borderStrong.withValues(alpha: 0.8)),
            ),
            child: Icon(
              icon,
              size: 19,
              color: gold ? BttColors.gold : BttColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Brand header from the mockups: BT monogram, serif Btmus, the name
/// engraved under it, glass actions on the right. Identity unchanged.
class BtHeader extends StatelessWidget {
  final List<Widget> actions;

  const BtHeader({super.key, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
                color: BttColors.borderStrong.withValues(alpha: 0.9)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x5907030E),
                  blurRadius: 18,
                  offset: Offset(0, 8)),
            ],
          ),
          child: const BttLogoMark(size: 44, rounded: true),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            label: 'Btmus by Taboubi Ahmed',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Btmus',
                  style: Theme.of(context)
                      .textTheme
                      .headlineMedium
                      ?.copyWith(fontSize: 21, height: 1.05),
                ),
                const SizedBox(height: 2),
                Text(
                  'BY TABOUBI AHMED',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: BttColors.gold.withValues(alpha: 0.85),
                        fontSize: 8.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 2.4,
                      ),
                ),
              ],
            ),
          ),
        ),
        for (final (i, action) in actions.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          action,
        ],
      ],
    );
  }
}

/// The machined gold play/pause disc.
class BtDisc extends StatelessWidget {
  final double size;
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  const BtDisc({
    super.key,
    this.size = 58,
    required this.icon,
    this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final disc = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: btDiscGradient(),
        border: Border.all(color: BttColors.goldBright.withValues(alpha: 0.65)),
        boxShadow: [
          BoxShadow(
            color: BttColors.goldDeep.withValues(alpha: 0.38),
            blurRadius: 26,
            offset: const Offset(0, 10),
          ),
          const BoxShadow(
              color: Color(0x4D07030E), blurRadius: 14, offset: Offset(0, 6)),
        ],
      ),
      child: Icon(icon, size: size * 0.44, color: const Color(0xFF2A1608)),
    );
    final tappable = onTap == null
        ? disc
        : Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: disc,
            ),
          );
    return tooltip == null
        ? tappable
        : Tooltip(message: tooltip!, child: tappable);
  }
}

/// `m:ss`, or empty when the duration is honestly unknown.
String seaDuration(int seconds) {
  if (seconds <= 0) return '';
  final m = seconds ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// Thousands separators for real collection counts (1,284 — never faked).
String seaCount(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}

/// Eyebrow + greeting for the hour. Pure, so it is testable.
({String eyebrow, String greeting}) salonGreeting(DateTime now) {
  final h = now.hour;
  if (h >= 5 && h < 12) {
    return (eyebrow: 'The morning collection', greeting: 'Good morning,');
  }
  if (h >= 12 && h < 18) {
    return (eyebrow: 'The afternoon collection', greeting: 'Good afternoon,');
  }
  if (h >= 18) {
    return (eyebrow: 'The evening collection', greeting: 'Good evening,');
  }
  return (eyebrow: 'The night collection', greeting: 'Still up,');
}
