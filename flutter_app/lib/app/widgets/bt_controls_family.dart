// BT controls family — Ahmed, 2026-12-25 (preview-approved).
//
// Laws: two colours per control, never three (the BT oil bubble is
// the one four-colour exception); colour emerges, never just
// appears; whole-label ink follows the dominant section; red is
// implicated but blue holds dominance; Plus Jakarta Sans labels;
// real drawn icons only, never emoji/glyphs; reduced motion
// respected everywhere.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';

const _font = 'PlusJakartaSans';
const _ivory = BtFlowColors.ivory;
const _softBlue = BtFlowColors.blueCurrentBright;
const _darkBlue = BtFlowColors.blueBase;
const _red = BtFlowColors.crimsonBright;

TextStyle _label(Color ink, [double size = 14]) => TextStyle(
      fontFamily: _font,
      fontSize: size,
      fontWeight: FontWeight.w600,
      color: ink,
    );

BorderRadius _flowRadius(double r) => BorderRadius.only(
      topLeft: Radius.circular(r),
      topRight: Radius.circular(r),
      bottomRight: Radius.circular(r),
      bottomLeft: Radius.circular(r * 0.55),
    );

// ---------------------------------------------------------------------------
// BT oil buttons — Ahmed audit 2026-12-25, items 9/10/16 (preview
// bt-player-buttons-oil.html + bt-player-options-large.html, approved).
//
// PERF LAW (item 11, Ahmed's top priority): oil is painted, never
// blurred. Each button is ONE CustomPaint: a base fill + up to four
// radial-gradient blobs (gradient alpha falloff replaces the preview's
// CSS blur — no MaskFilter, no BackdropFilter, no saveLayer). A phase
// ValueNotifier repaints only that paint; the widget tree never
// rebuilds per frame. Tickers stop when the route is covered
// (TickerMode), when animations are disabled, and in low-resources
// mode — except play/pause, which keeps animating slower/cheaper
// (item 16: only play/pause keeps animation).
// ---------------------------------------------------------------------------

const _soft = Color(0xFF7FB3D5);
const _softLight = Color(0xFFB9D9EC);
const _bright = BtFlowColors.blueCurrentBright;
const _current = BtFlowColors.blueCurrent;
const _deep = BtFlowColors.blueDeep;
const _crimson = BtFlowColors.crimson;

/// One oil recipe: a base liquid plus swimming blobs (colour, weight).
/// Weight is blob radius as a fraction of the button's short side —
/// the dominant pair is simply the two heaviest blobs. Every transport
/// button contains ALL colours; only the dominants differ (item 9).
/// Menu specs carry NO ivory: only text/symbols are white (item 10).
class BtOilSpec {
  const BtOilSpec(this.base, this.blobs);
  final Color base;
  final List<(Color, double)> blobs;

  /// Shuffle: white + red dominant.
  static const shuffle = BtOilSpec(_ivory, [
    (_ivory, 0.95),
    (_red, 0.82),
    (_bright, 0.40),
    (_deep, 0.36),
  ]);

  /// Previous: two blues dominant.
  static const previous = BtOilSpec(_darkBlue, [
    (_bright, 0.88),
    (_current, 0.84),
    (_ivory, 0.32),
    (_red, 0.30),
  ]);

  /// Middle: the exact BT oil bubble — ivory / bright / deep /
  /// crimson, all heavy, NO white dot.
  static const bubble = BtOilSpec(_current, [
    (_ivory, 0.80),
    (_bright, 0.84),
    (_deep, 0.82),
    (_red, 0.82),
  ]);

  /// Next: blue + red dominant.
  static const next = BtOilSpec(_darkBlue, [
    (_current, 0.86),
    (_red, 0.84),
    (_ivory, 0.32),
    (_bright, 0.38),
  ]);

  /// Repeat: soft blue + red dominant.
  static const repeat = BtOilSpec(_soft, [
    (_softLight, 0.88),
    (_red, 0.78),
    (_deep, 0.34),
    (_ivory, 0.32),
  ]);

  /// Large "Player options" pill: mostly red, others floating,
  /// no white in the oil.
  static const options = BtOilSpec(_crimson, [
    (_red, 1.05),
    (_bright, 0.52),
    (_deep, 0.58),
  ]);

  // Menu option dominants (item 10): each option its own pair,
  // minimum/no white in the oil.
  static const menuBlue = BtOilSpec(_darkBlue, [
    (_bright, 0.80),
    (_crimson, 0.55),
    (_deep, 0.60),
  ]);
  static const menuRed = BtOilSpec(_crimson, [
    (_red, 0.90),
    (_current, 0.55),
    (_deep, 0.50),
  ]);
  static const menuBright = BtOilSpec(_bright, [
    (_red, 0.70),
    (_darkBlue, 0.75),
    (_deep, 0.45),
  ]);
  static const menuDeep = BtOilSpec(_deep, [
    (_crimson, 0.65),
    (_bright, 0.60),
    (_darkBlue, 0.70),
  ]);
  static const menuSoftRed = BtOilSpec(Color(0xFF5E93B8), [
    (_crimson, 0.80),
    (_deep, 0.50),
    (_bright, 0.55),
  ]);
}

enum BtOilShape {
  /// Round flow shape, one tighter corner (transport side buttons).
  flow,

  /// Breathing, gently deforming bubble (play/pause middle).
  bubble,

  /// Wide pill, tight bottom-left corner (options / menu rows).
  pill,
}

/// An oily BT button. Tap fires a shockwave centre -> edges; with
/// [absorbShock] (pause tap) the wave is absorbed edges -> centre.
/// [playing] = faster oil, big ivory wave then big red, thin turning
/// edge + soft blink, gentle shape deform. Paused = slow drift, no
/// edge. Hold callbacks support press-and-hold fast-forward/rewind;
/// raise [speedFactor] while held so the oil runs faster.
class BtOilButton extends StatefulWidget {
  const BtOilButton({
    super.key,
    required this.spec,
    required this.child,
    this.onTap,
    this.onHoldStart,
    this.onHoldEnd,
    this.size = 54,
    this.width,
    this.height,
    this.shape = BtOilShape.flow,
    this.playing = false,
    this.active = false,
    this.absorbShock = false,
    this.speedFactor = 1.0,
    this.freezeInLow = true,
    this.animated = true,
    this.semanticLabel,
  });

  final BtOilSpec spec;
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onHoldStart;
  final VoidCallback? onHoldEnd;

  /// Square size unless [width]/[height] are given (pills).
  final double size;
  final double? width;
  final double? height;
  final BtOilShape shape;

  /// Play/pause playing state (edge, wave, deform, faster oil).
  final bool playing;

  /// Selected state (shuffle/repeat on): thin ivory edge + dot.
  final bool active;

  /// Read at tap time: true = shockwave absorbed edges -> centre.
  final bool absorbShock;

  /// Oil speed multiplier (raise while held for FF/rewind).
  final double speedFactor;

  /// Item 16: freeze in low-resources mode. Play/pause passes false
  /// and keeps animating, slower.
  final bool freezeInLow;

  /// Master animation switch (e.g. mini-player next stays static).
  final bool animated;
  final String? semanticLabel;

  @override
  State<BtOilButton> createState() => _BtOilButtonState();
}

class _BtOilButtonState extends State<BtOilButton>
    with TickerProviderStateMixin {
  // One-second clock used only as a dt source; phase accumulates so
  // speed changes (play/pause, hold, low mode) never jump the oil.
  late final AnimationController _clock;
  late final AnimationController _shock;
  final ValueNotifier<double> _phase = ValueNotifier<double>(0);
  double _speed = 0;
  Duration? _lastTick;
  bool _disableAnimations = false;
  bool _pressed = false;
  bool _shockAbsorb = false;

  @override
  void initState() {
    super.initState();
    _clock =
        AnimationController(vsync: this, duration: const Duration(seconds: 1))
          ..addListener(_tick);
    _shock = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 650));
    BtResourceMode.low.addListener(_syncAnimation);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _syncAnimation();
  }

  @override
  void didUpdateWidget(BtOilButton old) {
    super.didUpdateWidget(old);
    if (old.animated != widget.animated ||
        old.freezeInLow != widget.freezeInLow) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_syncAnimation);
    _clock.dispose();
    _shock.dispose();
    _phase.dispose();
    super.dispose();
  }

  bool get _shouldAnimate =>
      widget.animated &&
      !_disableAnimations &&
      !(BtResourceMode.low.value && widget.freezeInLow);

  void _syncAnimation() {
    if (!mounted) return;
    if (_shouldAnimate && !_clock.isAnimating) {
      _lastTick = null;
      _clock.repeat();
    } else if (!_shouldAnimate && _clock.isAnimating) {
      _clock.stop();
    }
  }

  double get _targetSpeed {
    var speed = widget.playing
        ? 1.7
        : (widget.shape == BtOilShape.bubble ? 0.35 : 0.55);
    speed *= widget.speedFactor;
    // Low-resources play/pause keeps animation, slower/cheaper.
    if (BtResourceMode.low.value) speed *= 0.45;
    return speed;
  }

  void _tick() {
    final now = _clock.lastElapsedDuration;
    if (now == null) return;
    final last = _lastTick;
    _lastTick = now;
    if (last == null) return;
    final dt = ((now - last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    if (dt <= 0) return;
    // Ease speed toward target: play/pause/hold transitions swell
    // and settle instead of snapping.
    _speed += (_targetSpeed - _speed) * math.min(1.0, dt * 3.0);
    _phase.value += dt * _speed;
  }

  void _fireShock() {
    if (_disableAnimations) return;
    _shockAbsorb = widget.absorbShock;
    _shock.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width ?? widget.size;
    final h = widget.height ?? widget.size;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) {
          _fireShock();
          if (!_pressed) setState(() => _pressed = true);
        },
        onTapUp: (_) {
          if (_pressed) setState(() => _pressed = false);
        },
        onTapCancel: () {
          if (_pressed) setState(() => _pressed = false);
        },
        onTap: widget.onTap,
        onLongPressStart:
            widget.onHoldStart == null ? null : (_) => widget.onHoldStart!(),
        onLongPressEnd:
            widget.onHoldEnd == null ? null : (_) => widget.onHoldEnd!(),
        onLongPressCancel: widget.onHoldEnd,
        child: AnimatedScale(
          scale: _pressed ? 0.92 : 1.0,
          duration: _disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: RepaintBoundary(
            child: SizedBox(
              width: w,
              height: h,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CustomPaint(
                    painter: _BtOilPainter(
                      spec: widget.spec,
                      shape: widget.shape,
                      playing: widget.playing,
                      active: widget.active,
                      phase: _phase,
                      shock: _shock,
                      shockAbsorb: () => _shockAbsorb,
                    ),
                  ),
                  Center(
                    child: widget.semanticLabel == null
                        ? widget.child
                        : ExcludeSemantics(child: widget.child),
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

/// Paints one oil button. Repaints from [phase]/[shock] listenables
/// only — no widget rebuilds, no blur filters.
class _BtOilPainter extends CustomPainter {
  _BtOilPainter({
    required this.spec,
    required this.shape,
    required this.playing,
    required this.active,
    required this.phase,
    required this.shock,
    required this.shockAbsorb,
    this.shadow = true,
  }) : super(repaint: Listenable.merge([phase, shock]));

  final BtOilSpec spec;
  final BtOilShape shape;
  final bool playing;
  final bool active;
  final ValueNotifier<double> phase;
  final Animation<double> shock;
  final bool Function() shockAbsorb;
  final bool shadow;

  static const _anchors = <Offset>[
    Offset(0.28, 0.30),
    Offset(0.74, 0.72),
    Offset(0.78, 0.24),
    Offset(0.22, 0.80),
  ];

  Path _outline(Size size, double t) {
    final rect = Offset.zero & size;
    switch (shape) {
      case BtOilShape.flow:
        final r = size.shortestSide / 2;
        return Path()
          ..addRRect(RRect.fromRectAndCorners(
            rect,
            topLeft: Radius.circular(r),
            topRight: Radius.circular(r),
            bottomRight: Radius.circular(r),
            bottomLeft: Radius.circular(r * 0.45),
          ));
      case BtOilShape.pill:
        final r = math.min(34.0, size.height / 2);
        return Path()
          ..addRRect(RRect.fromRectAndCorners(
            rect,
            topLeft: Radius.circular(r),
            topRight: Radius.circular(r),
            bottomRight: Radius.circular(r),
            bottomLeft: Radius.circular(r * 0.42),
          ));
      case BtOilShape.bubble:
        // Breathing flow shape; playing deforms a little more.
        final amp = playing ? 0.07 : 0.035;
        final s = math.sin(t * 1.15) * amp;
        final c = math.cos(t * 0.95) * amp;
        Radius corner(double fx, double fy) =>
            Radius.elliptical(size.width * fx, size.height * fy);
        return Path()
          ..addRRect(RRect.fromRectAndCorners(
            rect,
            topLeft: corner(0.58 + s, 0.48 + c),
            topRight: corner(0.42 - s, 0.55 - c),
            bottomRight: corner(0.55 - c, 0.45 + s),
            bottomLeft: corner(0.45 + c, 0.52 - s),
          ));
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = phase.value;
    final outline = _outline(size, t);
    final short = size.shortestSide;

    // Soft grounding shadow: one offset dark path, no blur filter.
    if (shadow) {
      canvas.drawPath(
        outline.shift(Offset(0, short * 0.05)),
        Paint()..color = Colors.black.withValues(alpha: 0.30),
      );
    }

    canvas.save();
    canvas.clipPath(outline);
    canvas.drawRect(Offset.zero & size, Paint()..color = spec.base);

    final wide = size.width > size.height * 1.6;
    for (var i = 0; i < spec.blobs.length; i++) {
      final (color, weight) = spec.blobs[i];
      final anchor = _anchors[i % _anchors.length];
      final drift = wide ? 0.10 : 0.14;
      final center = Offset(
        size.width *
            (anchor.dx + math.sin(t * (0.9 + i * 0.13) + i * 1.7) * drift),
        size.height *
            (anchor.dy + math.cos(t * (0.8 + i * 0.11) + i * 2.3) * drift),
      );
      var radius = short * weight * (wide ? 1.45 : 1.0);
      if (playing && spec.blobs.length > 3) {
        // Big ivory wave, then big red (preview playing state).
        if (i == 0) {
          final wave = math.max(0.0, math.sin(t * 1.4));
          radius *= 1.0 + 0.45 * wave * wave;
        } else if (i == 3) {
          final wave = math.max(0.0, math.sin(t * 1.4 + math.pi));
          radius *= 1.0 + 0.45 * wave * wave;
        }
      }
      final blobRect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: 0.95),
              color.withValues(alpha: 0.55),
              color.withValues(alpha: 0.0),
            ],
            stops: const [0.0, 0.55, 1.0],
          ).createShader(blobRect),
      );
    }

    // Shockwave: centre -> edges on tap; absorbed edges -> centre
    // on pause. One stroked circle, clipped to the oil.
    final shockT = shock.value;
    if (shockT > 0 && shockT < 1) {
      final eased = Curves.easeOutCubic.transform(shockT);
      final frac = shockAbsorb() ? 1.0 - eased : eased;
      canvas.drawCircle(
        size.center(Offset.zero),
        short * (0.06 + 0.52 * frac),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6 + 2.2 * (1 - shockT)
          ..color = _ivory.withValues(alpha: 0.85 * (1 - shockT)),
      );
    }
    canvas.restore();

    // Playing: thin turning edge + soft blink. Paused: no edge.
    if (playing) {
      final blink = 0.55 + 0.35 * math.sin(t * 2.2);
      final inset = (Offset.zero & size).deflate(1.2);
      canvas.drawPath(
        _outline(inset.size, t).shift(inset.topLeft),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..shader = SweepGradient(
            colors: [
              _ivory.withValues(alpha: blink),
              _bright.withValues(alpha: blink),
              _red.withValues(alpha: blink),
              _deep.withValues(alpha: blink),
              _ivory.withValues(alpha: blink),
            ],
            transform: GradientRotation(t * 1.6),
          ).createShader(Offset.zero & size),
      );
    } else if (active) {
      final inset = (Offset.zero & size).deflate(1.2);
      canvas.drawPath(
        _outline(inset.size, t).shift(inset.topLeft),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = _ivory.withValues(alpha: 0.9),
      );
      canvas.drawCircle(
        Offset(size.width / 2, size.height - short * 0.13),
        short * 0.045,
        Paint()..color = _ivory,
      );
    }
  }

  @override
  bool shouldRepaint(_BtOilPainter old) =>
      old.spec != spec ||
      old.shape != shape ||
      old.playing != playing ||
      old.active != active;
}

/// The BT oil bubble: four colours moving into each other inside a
/// flow shape, never mixing, never still. Loading/scanning and the
/// sidebar edge bubble are this element at different sizes.
class BtOilBubble extends StatefulWidget {
  const BtOilBubble({super.key, this.size = 56, this.onTap});
  final double size;
  final VoidCallback? onTap;
  @override
  State<BtOilBubble> createState() => _BtOilBubbleState();
}

class _BtOilBubbleState extends State<BtOilBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_sync);
  }

  void _sync() {
    if (!mounted) return;
    final freeze =
        BtResourceMode.low.value || MediaQuery.disableAnimationsOf(context);
    if (freeze) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            painter: _OilPainter(_c.value),
          ),
        ),
      ),
    );
  }
}

class _OilPainter extends CustomPainter {
  _OilPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    // Same cheap gradient oil as the player buttons; NO white dot
    // (Ahmed item 9) and no blur filter (item 11 perf).
    _BtOilPainter(
      spec: BtOilSpec.bubble,
      shape: size.width > size.height * 1.3 ? BtOilShape.pill : BtOilShape.flow,
      playing: false,
      active: false,
      phase: ValueNotifier<double>(t * math.pi * 2),
      shock: const AlwaysStoppedAnimation<double>(0),
      shockAbsorb: () => false,
      shadow: false,
    ).paint(canvas, size);
  }

  @override
  bool shouldRepaint(_OilPainter old) => old.t != t;
}

/// Loading = the BT oil bubble, always.
class BtOilLoading extends StatelessWidget {
  const BtOilLoading({super.key, this.size = 64, this.label});
  final double size;
  final String? label;
  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BtOilBubble(size: size),
        if (label != null) ...[
          const SizedBox(height: 12),
          Text(label!, style: _label(_ivory, 13)),
        ],
      ],
    );
  }
}

/// Radio: white droplet, blue (or red) emerges upward inside it,
/// white core emerges in the middle.
class BtRadio extends StatelessWidget {
  const BtRadio({
    super.key,
    required this.selected,
    required this.onTap,
    this.red = false,
  });
  final bool selected;
  final VoidCallback onTap;
  final bool red;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final sea = red ? _red : _darkBlue;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: ClipRRect(
            borderRadius: _flowRadius(14),
            child: SizedBox(
              width: 28,
              height: 28,
              child: Stack(
                children: [
                  const ColoredBox(color: _ivory),
                  AnimatedAlign(
                    duration: reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 380),
                    curve: Curves.easeOutCubic,
                    alignment:
                        selected ? Alignment.center : const Alignment(0, 2.2),
                    child: FractionallySizedBox(
                      widthFactor: 1.5,
                      heightFactor: 1.1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: sea,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.elliptical(60, 30),
                            topRight: Radius.elliptical(60, 30),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: AnimatedScale(
                      scale: selected ? 1 : 0,
                      duration: reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 300),
                      curve: Curves.easeOutBack,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: _ivory,
                          shape: BoxShape.circle,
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

/// Checklist, unusual: droplet rounds toward a circle as the sea
/// rises, white check draws itself, sea-line grows under the label.
class BtChecklistTile extends StatelessWidget {
  const BtChecklistTile({
    super.key,
    required this.label,
    required this.checked,
    required this.onTap,
    this.red = false,
  });
  final String label;
  final bool checked;
  final VoidCallback onTap;
  final bool red;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final sea = red ? _red : _darkBlue;
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 380);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            AnimatedContainer(
              duration: dur,
              curve: Curves.easeOutCubic,
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: checked ? sea : _ivory,
                borderRadius: BorderRadius.circular(checked ? 14 : 9),
              ),
              child: AnimatedOpacity(
                opacity: checked ? 1 : 0,
                duration: dur,
                child: const Icon(Icons.check_rounded, size: 18, color: _ivory),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: _label(_ivory)),
                  const SizedBox(height: 3),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1,
                    child: AnimatedContainer(
                      duration: dur,
                      curve: Curves.easeOutCubic,
                      height: 2.5,
                      width: checked ? 120 : 0,
                      decoration: BoxDecoration(
                        color: _red,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Text input: edges follow the moving colour pattern, animating;
/// never the inside. Focus runs the edge faster and rounds corners.
class BtSeaTextField extends StatefulWidget {
  const BtSeaTextField({
    super.key,
    this.controller,
    this.hint,
    this.red = false,
    this.onChanged,
  });
  final TextEditingController? controller;
  final String? hint;
  final bool red;
  final ValueChanged<String>? onChanged;
  @override
  State<BtSeaTextField> createState() => _BtSeaTextFieldState();
}

class _BtSeaTextFieldState extends State<BtSeaTextField>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_sync);
  }

  void _sync() {
    if (!mounted) return;
    final freeze =
        BtResourceMode.low.value || MediaQuery.disableAnimationsOf(context);
    if (freeze) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.red ? _red : _softBlue;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        return Container(
          padding: const EdgeInsets.all(2.2),
          decoration: BoxDecoration(
            borderRadius: _flowRadius(_focused ? 22 : 16),
            gradient: SweepGradient(
              colors: [a, _ivory, a, _ivory, a],
              stops: const [0, 0.25, 0.5, 0.75, 1],
              transform: GradientRotation(t * math.pi * 2),
            ),
          ),
          child: child,
        );
      },
      child: ClipRRect(
        borderRadius: _flowRadius(15),
        child: ColoredBox(
          color: BtFlowColors.deepSea,
          child: Focus(
            onFocusChange: (f) => setState(() {
              _focused = f;
              _c.duration = Duration(seconds: f ? 2 : 5);
              if (_c.isAnimating) _c.repeat();
            }),
            child: TextField(
              controller: widget.controller,
              onChanged: widget.onChanged,
              style: _label(_ivory, 15),
              cursorColor: _ivory,
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: _label(_ivory.withValues(alpha: 0.45), 15),
                border: InputBorder.none,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Colour ramp shared by volume + progress: white -> soft blue
/// (25%) -> dark blue (50%) -> red (75%+), moving continuously.
Color btQuarterRamp(double v) {
  final x = v.clamp(0.0, 1.0);
  if (x < 0.25) return Color.lerp(_ivory, _softBlue, x / 0.25)!;
  if (x < 0.5) return Color.lerp(_softBlue, _darkBlue, (x - 0.25) / 0.25)!;
  if (x < 0.75) return Color.lerp(_darkBlue, _red, (x - 0.5) / 0.25)!;
  return _red;
}

/// Volume bar (Btmus boost travel): fill + thumb core follow the
/// quarter ramp continuously while sliding.
class BtVolumeBar extends StatelessWidget {
  const BtVolumeBar({super.key, required this.value, this.onChanged});
  final double value; // 0..1 across boost travel
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    return _BtBar(
      value: value,
      fillColor: btQuarterRamp(value),
      thumbColor: btQuarterRamp(value),
      onChanged: onChanged,
    );
  }
}

/// Seek bar: blue at song start becoming red at the end; control
/// circle always the opposite colour.
class BtSeekBar extends StatelessWidget {
  const BtSeekBar({super.key, required this.value, this.onChanged});
  final double value;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final fill = Color.lerp(_darkBlue, _red, value.clamp(0.0, 1.0))!;
    final thumb = Color.lerp(_red, _darkBlue, value.clamp(0.0, 1.0))!;
    return _BtBar(
      value: value,
      fillColor: fill,
      thumbColor: thumb,
      onChanged: onChanged,
    );
  }
}

/// Progress: colours emerge like the volume bar as it fills.
class BtProgressBar extends StatelessWidget {
  const BtProgressBar({super.key, required this.value});
  final double value;
  @override
  Widget build(BuildContext context) {
    return _BtBar(
      value: value,
      fillColor: btQuarterRamp(value),
      thumbColor: btQuarterRamp(value),
      showThumb: false,
    );
  }
}

class _BtBar extends StatelessWidget {
  const _BtBar({
    required this.value,
    required this.fillColor,
    required this.thumbColor,
    this.onChanged,
    this.showThumb = true,
  });
  final double value;
  final Color fillColor;
  final Color thumbColor;
  final ValueChanged<double>? onChanged;
  final bool showThumb;

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        void handle(Offset local) {
          if (onChanged == null) return;
          onChanged!((local.dx / constraints.maxWidth).clamp(0.0, 1.0));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => handle(d.localPosition),
          onHorizontalDragUpdate: (d) => handle(d.localPosition),
          child: SizedBox(
            height: 36,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 7,
                  decoration: BoxDecoration(
                    color: _ivory.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: v,
                  child: Container(
                    height: 7,
                    decoration: BoxDecoration(
                      color: fillColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                if (showThumb)
                  Align(
                    alignment: Alignment(v * 2 - 1, 0),
                    child: Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: _ivory,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: thumbColor,
                            shape: BoxShape.circle,
                          ),
                        ),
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
}

/// Chip whose colour emerges from a direction that varies per chip
/// (seeded by index): bottom, top, left, right in rotation.
class BtDirectionalChip extends StatelessWidget {
  const BtDirectionalChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.index = 0,
    this.red = false,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int index;
  final bool red;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final sea = red ? _red : _darkBlue;
    final alignments = [
      const Alignment(0, 2.0),
      const Alignment(0, -2.0),
      const Alignment(-2.0, 0),
      const Alignment(2.0, 0),
    ];
    final from = alignments[index.abs() % 4];
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: _flowRadius(19),
        child: SizedBox(
          height: 38,
          child: Stack(
            children: [
              const Positioned.fill(child: ColoredBox(color: _ivory)),
              Positioned.fill(
                child: AnimatedAlign(
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 420),
                  curve: Curves.easeOutCubic,
                  alignment: selected ? Alignment.center : from,
                  child: FractionallySizedBox(
                    widthFactor: 1.6,
                    heightFactor: 1.6,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: sea,
                        borderRadius: BorderRadius.circular(60),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    label,
                    style: _label(selected ? _ivory : _darkBlue, 13.5),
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

/// Bottom sheet opening as two colours like oil and water:
/// touching, moving, never mixing.
Future<T?> showBtOilSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (context) => _BtOilSheet(child: builder(context)),
  );
}

class _BtOilSheet extends StatefulWidget {
  const _BtOilSheet({required this.child});
  final Widget child;
  @override
  State<_BtOilSheet> createState() => _BtOilSheetState();
}

class _BtOilSheetState extends State<_BtOilSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );

  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_sync);
  }

  void _sync() {
    if (!mounted) return;
    final freeze =
        BtResourceMode.low.value || MediaQuery.disableAnimationsOf(context);
    if (freeze) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(30),
        topRight: Radius.circular(30),
        bottomLeft: Radius.circular(14),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => CustomPaint(
                painter: _OilWaterPainter(_c.value),
              ),
            ),
          ),
          SafeArea(top: false, child: widget.child),
        ],
      ),
    );
  }
}

class _OilWaterPainter extends CustomPainter {
  _OilWaterPainter(this.t);
  final double t;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _darkBlue);
    final wave = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width; x += 8) {
      final y = size.height * 0.62 +
          math.sin(x / size.width * math.pi * 2 + t * math.pi * 2) *
              size.height *
              0.05;
      wave.lineTo(x, y);
    }
    wave
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(wave, Paint()..color = _red.withValues(alpha: 0.85));
  }

  @override
  bool shouldRepaint(_OilWaterPainter old) => old.t != t;
}

/// Sidebar: never the three-lines hamburger. A flow-shape BT oil
/// bubble on the extreme edge; tap and the colours pour into the
/// big menu, which is the same oil bubble animation, big. Menu
/// elements are mini oil bubbles emerging from varying directions.
class BtSidebarBubble extends StatefulWidget {
  const BtSidebarBubble({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });
  final List<(IconData, String)> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  @override
  State<BtSidebarBubble> createState() => _BtSidebarBubbleState();
}

class _BtSidebarBubbleState extends State<BtSidebarBubble> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 520);
    return Stack(
      children: [
        if (_open)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _open = false),
              child: ColoredBox(color: Colors.black.withValues(alpha: 0.35)),
            ),
          ),
        AnimatedPositioned(
          duration: dur,
          curve: Curves.easeOutCubic,
          left: _open ? 0 : -150,
          top: 0,
          bottom: 0,
          width: 264,
          child: ClipRRect(
            borderRadius: const BorderRadius.only(
              topRight: Radius.circular(34),
              bottomRight: Radius.circular(34),
              bottomLeft: Radius.circular(16),
            ),
            child: Stack(
              children: [
                const Positioned.fill(child: _AnimatedOilFill()),
                SafeArea(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 28, 18, 18),
                    children: [
                      for (var i = 0; i < widget.items.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _SidebarItem(
                            icon: widget.items[i].$1,
                            label: widget.items[i].$2,
                            selected: i == widget.selectedIndex,
                            index: i,
                            onTap: () {
                              widget.onSelected(i);
                              setState(() => _open = false);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!_open)
          Positioned(
            left: -22,
            top: MediaQuery.sizeOf(context).height * 0.42,
            child: BtOilBubble(
              size: 58,
              onTap: () => setState(() => _open = true),
            ),
          ),
      ],
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.index,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: _flowRadius(24),
        child: SizedBox(
          height: 52,
          child: Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                    color: _ivory.withValues(alpha: selected ? 0.14 : 0.20)),
              ),
              if (selected)
                Positioned.fill(
                  child: AnimatedAlign(
                    duration: reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 480),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.center,
                    child: FractionallySizedBox(
                      widthFactor: 1.7,
                      heightFactor: 1.9,
                      child: const _AnimatedOilFill(),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _ivory,
                        borderRadius: _flowRadius(17),
                      ),
                      child: Icon(icon, size: 19, color: _darkBlue),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(label, style: _label(_ivory, 15))),
                    if (selected)
                      Container(
                        width: 9,
                        height: 9,
                        decoration: const BoxDecoration(
                          color: _ivory,
                          shape: BoxShape.circle,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom navigation: only there when needed. Ignored, it transforms
/// into a circle inside the screen with spinning colour edges;
/// tap opens it smoothly.
class BtCollapsingNav extends StatefulWidget {
  const BtCollapsingNav({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.ignoreAfter = const Duration(seconds: 4),
  });
  final List<(IconData, String)> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Duration ignoreAfter;
  @override
  State<BtCollapsingNav> createState() => _BtCollapsingNavState();
}

class _BtCollapsingNavState extends State<BtCollapsingNav> {
  bool _open = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(widget.ignoreAfter, () {
      if (mounted) setState(() => _open = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dur = reduce ? Duration.zero : const Duration(milliseconds: 480);
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: AnimatedSwitcher(
          duration: dur,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: _open
              ? Container(
                  key: const ValueKey('nav'),
                  margin: const EdgeInsets.symmetric(horizontal: 18),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: BtFlowColors.deepSea,
                    borderRadius: _flowRadius(28),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      for (var i = 0; i < widget.items.length; i++)
                        GestureDetector(
                          onTap: () {
                            widget.onSelected(i);
                            _arm();
                          },
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  widget.items[i].$1,
                                  size: 23,
                                  color: i == widget.selectedIndex
                                      ? _red
                                      : _ivory.withValues(alpha: 0.75),
                                ),
                                Text(
                                  widget.items[i].$2,
                                  style: _label(
                                    i == widget.selectedIndex
                                        ? _ivory
                                        : _ivory.withValues(alpha: 0.65),
                                    11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                )
              : BtOilBubble(
                  key: const ValueKey('orb'),
                  size: 56,
                  onTap: () {
                    setState(() => _open = true);
                    _arm();
                  },
                ),
        ),
      ),
    );
  }
}

/// Full-bleed living oil fill (menu background / selected item).
class _AnimatedOilFill extends StatefulWidget {
  const _AnimatedOilFill();
  @override
  State<_AnimatedOilFill> createState() => _AnimatedOilFillState();
}

class _AnimatedOilFillState extends State<_AnimatedOilFill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 8),
  );
  @override
  void initState() {
    super.initState();
    BtResourceMode.low.addListener(_sync);
  }

  void _sync() {
    if (!mounted) return;
    final freeze =
        BtResourceMode.low.value || MediaQuery.disableAnimationsOf(context);
    if (freeze) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void dispose() {
    BtResourceMode.low.removeListener(_sync);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => CustomPaint(painter: _OilPainter(_c.value)),
      );
}
