import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// LivingSea — Btmus 4.0 design engine (architecture §2).
///
/// One full-screen sea behind the shell. Each page owns a dominant
/// liquid (52%) with fixed ivory/neutral/grey-brown (25%), other palette colours (18%) and a 5% Nintendo Red current; changing [LivingSea.page]
/// morphs the sea in place over 650ms easeInOutCubic — old dominant
/// diminishes as the new one becomes, no dip to black, no cut.
///
/// Primary renderer is the fragment shader
/// `assets/shaders/living_sea.frag` (domain-warped fbm pale currents
/// over a deep dark base). If the shader asset is missing or fails to
/// compile (very old GPU), [SeaFallbackPainter] draws blurred
/// radial-gradient blobs with the same colours and drift.
///
/// NOTE for the integrator: the shader asset needs a pubspec entry
/// before the primary path can load:
///
/// ```yaml
/// flutter:
///   shaders:
///     - assets/shaders/living_sea.frag
/// ```
///
/// Until then (and in tests) the fallback renders automatically;
/// [LivingSea.forceFallback] pins it for tests/screenshots.

/// Pages that own a sea dominant (architecture §2.2).
/// Playlists/History share the library terracotta family via
/// [SeaPage.videos] / [SeaPage.library] at the call site.
enum SeaPage { home, library, importPage, connect, player, settings, videos }

/// btbg55 — Ahmed's background identity (named 2026-12-17), replacing
/// 85/15: 52% dominant
/// (morphs per page), 25% fixed ivory/neutral/grey-brown that never
/// changes across pages, 18% other palette colours, 5% Nintendo Red.
/// Fixed colours are pale soft liquids at low strength over the dark
/// base — never a bright paper background.
abstract final class SeaRecipe {
  static const double dominantWeight = 0.52;
  static const double fixedWeight = 0.25;
  static const double accentWeight = 0.18;
  static const double redWeight = 0.05;

  static const Color fixedIvory = Color(0xFFFAF9F5);
  static const Color fixedNeutral = Color(0xFFE5E1D6);
  static const Color fixedGreyBrown = Color(0xFF9E9688);

  /// Nintendo Red, shown as #E60012 pending Ahmed confirming the hex.
  /// One token: change here (and the .frag constant) when confirmed.
  static const Color nintendoRed = Color(0xFFE60012);

  /// Dark and bright modes use different shades of each palette
  /// colour: darker/deeper in dark mode, brighter/paler in bright
  /// mode. Logo/text always opposite the background (white on dark,
  /// black #141413 on light).
  static Color shade(Color colour, Brightness brightness) =>
      brightness == Brightness.dark
          ? Color.lerp(colour, const Color(0xFF0A0A09), 0.18)!
          : Color.lerp(colour, const Color(0xFFFAF9F5), 0.28)!;

  static Color fixedShade(Color colour, Brightness brightness) =>
      brightness == Brightness.dark
          ? Color.lerp(colour, const Color(0xFF35332E), 0.35)!
          : colour;
}

/// One page's sea colours: [dominant] is the 52% liquid, [accent] the
/// 18% other-palette liquid. Fixed 25% and red 5% live in [SeaRecipe]
/// (btbg55). Colours are the pale, desaturated derivatives
/// extracted from design v2 (screens.html blob palette), never bright
/// paper.
@immutable
class SeaDominant {
  const SeaDominant({required this.dominant, required this.accent});

  final Color dominant;
  final Color accent;
}

/// Dominants table, btbg55 52/25/18/5 (2026-12-17). Every dominant is a
/// distinct colour even inside a family (library / player / videos are
/// three depths of terracotta) so a morph always visibly travels.
const Map<SeaPage, SeaDominant> seaDominants = {
  // Pale BT Blue (design v2 b-blue core), terracotta accent.
  SeaPage.home: SeaDominant(
    dominant: Color(0xFF8CBED4),
    accent: Color(0xFFE9AC94),
  ),
  // Pale Terracotta (b-terra core), blue accent.
  SeaPage.library: SeaDominant(
    dominant: Color(0xFFE9AC94),
    accent: Color(0xFF57B6D9),
  ),
  // Blue -> terracotta stream: deeper blue dominant, strong
  // terracotta stream accent.
  SeaPage.importPage: SeaDominant(
    dominant: Color(0xFF57B6D9),
    accent: Color(0xFFE0704F),
  ),
  // Warm ivory/brown kept dark (b-brown), blue accent.
  SeaPage.connect: SeaDominant(
    dominant: Color(0xFF9E9688),
    accent: Color(0xFF57B6D9),
  ),
  // Terracotta, the player's own colour (later artwork-tinted),
  // pale blue accent.
  SeaPage.player: SeaDominant(
    dominant: Color(0xFFE0704F),
    accent: Color(0xFF7FD0EE),
  ),
  // Deep black/ivory: dark warm derivative of ivory so currents stay
  // faintly visible over the base, blue accent.
  SeaPage.settings: SeaDominant(
    dominant: Color(0xFF35332E),
    accent: Color(0xFF57B6D9),
  ),
  // Library terracotta family, mid depth, blue accent.
  SeaPage.videos: SeaDominant(
    dominant: Color(0xFFD98A6B),
    accent: Color(0xFF57B6D9),
  ),
};

/// Mod theme overrides (Phase 6 Layer A). A theme mod may replace
/// page dominants; disabling/removing/safe-mode clears this map and
/// btbg55 returns exactly. Contrast guard lives in the mod runtime.
final Map<SeaPage, SeaDominant> seaDominantOverrides = {};

extension SeaPageDominant on SeaPage {
  SeaDominant get sea => seaDominantOverrides[this] ?? seaDominants[this]!;
}

/// Pure morph state: from-colours, to-colours, raw progress.
///
/// Retargeting mid-morph starts from the *currently blended* colours,
/// so fast tab switches never pop. The widget drives [advance] from
/// its ticker; unit tests drive it directly.
class SeaMorph {
  SeaMorph(SeaPage page)
      : _fromDominant = page.sea.dominant,
        _toDominant = page.sea.dominant,
        _fromAccent = page.sea.accent,
        _toAccent = page.sea.accent,
        _t = 1;

  /// Architecture §2.2: 650ms easeInOutCubic.
  static const Duration duration = Duration(milliseconds: 650);

  Color _fromDominant;
  Color _toDominant;
  Color _fromAccent;
  Color _toAccent;
  double _t;

  /// Raw (uneased) progress 0..1; 1 when settled.
  double get t => _t;

  /// Eased progress handed to the shader as `morphT`.
  double get easedT => Curves.easeInOutCubic.transform(_t.clamp(0.0, 1.0));

  bool get isMorphing => _t < 1;

  Color get fromDominant => _fromDominant;
  Color get toDominant => _toDominant;
  Color get fromAccent => _fromAccent;
  Color get toAccent => _toAccent;

  /// Currently visible dominant (what the fallback painter draws).
  Color get dominant => Color.lerp(_fromDominant, _toDominant, easedT)!;

  /// Currently visible accent (lerped in Dart, one shader uniform).
  Color get accent => Color.lerp(_fromAccent, _toAccent, easedT)!;

  /// Start morphing toward [page] from the colours visible right now.
  /// Retargeting the page already being approached is a no-op, so a
  /// redundant rebuild never restarts the morph.
  void retarget(SeaPage page) {
    final SeaDominant target = page.sea;
    if (target.dominant == _toDominant && target.accent == _toAccent) return;
    _fromDominant = dominant;
    _fromAccent = accent;
    _toDominant = target.dominant;
    _toAccent = target.accent;
    _t = 0;
  }

  /// Instant swap (reduce motion): settled on [page] immediately.
  void snapTo(SeaPage page) {
    _fromDominant = _toDominant = page.sea.dominant;
    _fromAccent = _toAccent = page.sea.accent;
    _t = 1;
  }

  void advance(Duration dt) {
    if (!isMorphing || dt <= Duration.zero) return;
    _t = (_t + dt.inMicroseconds / duration.inMicroseconds).clamp(0.0, 1.0);
  }
}

/// Idle frame throttle (architecture §2.1 performance budget): while
/// morphing the sea repaints at display rate; idle drift is capped at
/// 20fps (Phase 7 battery hardening). Pure logic, unit-tested.
class SeaFrameThrottle {
  /// ~20fps idle cap.
  static const Duration idleInterval = Duration(microseconds: 50000);

  Duration? _lastPaint;

  bool shouldPaint(Duration elapsed, {required bool morphing}) {
    if (morphing) {
      _lastPaint = elapsed;
      return true;
    }
    final Duration? last = _lastPaint;
    if (last == null || elapsed - last >= idleInterval) {
      _lastPaint = elapsed;
      return true;
    }
    return false;
  }

  void reset() => _lastPaint = null;
}

/// The living sea. Place as the bottom layer of the shell stack,
/// expanded to fill; it never takes pointer input.
class LivingSea extends StatefulWidget {
  const LivingSea({super.key, required this.page, this.forceFallback = false});

  final SeaPage page;

  /// Pin the [SeaFallbackPainter] (tests, fallback screenshot,
  /// shader-less builds). The shader is not even loaded.
  final bool forceFallback;

  @override
  State<LivingSea> createState() => _LivingSeaState();
}

class _LivingSeaState extends State<LivingSea>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const String _shaderAsset = 'assets/shaders/living_sea.frag';

  /// Drift clock (seconds). Starts composed, not at a symmetric t=0,
  /// so the reduce-motion static frame is a settled sea.
  double _time = 8;

  late final SeaMorph _morph = SeaMorph(widget.page);
  final SeaFrameThrottle _throttle = SeaFrameThrottle();
  late final Ticker _ticker;

  Duration? _lastAcceptedElapsed;
  bool _foreground = true;
  bool _reduceMotion = false;

  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  bool _shaderLoading = false;
  bool _shaderFailed = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    if (!widget.forceFallback) unawaited(_loadShader());
  }

  Future<void> _loadShader() async {
    if (_shaderLoading || _program != null || _shaderFailed) return;
    _shaderLoading = true;
    try {
      final ui.FragmentProgram program =
          await ui.FragmentProgram.fromAsset(_shaderAsset);
      if (!mounted) return;
      setState(() {
        _program = program;
        _shader = program.fragmentShader();
      });
    } catch (_) {
      // Missing pubspec shaders entry or shader compile failure on a
      // very old GPU: the blurred-blob fallback is the designed path,
      // not an error state.
      if (mounted) setState(() => _shaderFailed = true);
    } finally {
      _shaderLoading = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion != _reduceMotion) {
      _reduceMotion = reduceMotion;
      if (_reduceMotion) _morph.snapTo(widget.page);
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(LivingSea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page != oldWidget.page) {
      if (_reduceMotion) {
        _morph.snapTo(widget.page);
      } else {
        _morph.retarget(widget.page);
      }
    }
    if (!widget.forceFallback && oldWidget.forceFallback) {
      unawaited(_loadShader());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pause when backgrounded; content above never repaints for sea.
    _foreground = state == AppLifecycleState.resumed;
    _syncTicker();
  }

  void _syncTicker() {
    final bool shouldRun = _foreground && !_reduceMotion;
    if (shouldRun && !_ticker.isActive) {
      _throttle.reset();
      _lastAcceptedElapsed = null;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration elapsed) {
    if (!_throttle.shouldPaint(elapsed, morphing: _morph.isMorphing)) return;
    final Duration? last = _lastAcceptedElapsed;
    _lastAcceptedElapsed = elapsed;
    // Clamp hitches / resume gaps so the sea never jumps.
    final double dtSeconds =
        last == null ? 0 : math.min((elapsed - last).inMicroseconds / 1e6, 0.1);
    if (dtSeconds <= 0 && !_morph.isMorphing) return;
    _time += dtSeconds;
    _morph.advance(Duration(microseconds: (dtSeconds * 1e6).round()));
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui.FragmentShader? shader = widget.forceFallback ? null : _shader;
    final CustomPainter painter = shader != null
        ? _SeaShaderPainter(
            shader: shader,
            time: _time,
            fromDominant: _morph.fromDominant,
            toDominant: _morph.toDominant,
            accent: _morph.accent,
            morphT: _morph.easedT,
          )
        : SeaFallbackPainter(
            time: _time,
            dominant: _morph.dominant,
            accent: _morph.accent,
          );
    return RepaintBoundary(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: SizedBox.expand(child: CustomPaint(painter: painter)),
        ),
      ),
    );
  }
}

/// Shader painter: one quad, uniforms in declaration order
/// (see living_sea.frag header for the index map).
class _SeaShaderPainter extends CustomPainter {
  const _SeaShaderPainter({
    required this.shader,
    required this.time,
    required this.fromDominant,
    required this.toDominant,
    required this.accent,
    required this.morphT,
  });

  final ui.FragmentShader shader;
  final double time;
  final Color fromDominant;
  final Color toDominant;
  final Color accent;
  final double morphT;

  void _setColour(int index, Color colour) {
    shader
      ..setFloat(index, colour.r)
      ..setFloat(index + 1, colour.g)
      ..setFloat(index + 2, colour.b)
      ..setFloat(index + 3, colour.a);
  }

  @override
  void paint(Canvas canvas, Size size) {
    shader
      ..setFloat(0, time)
      ..setFloat(1, size.width)
      ..setFloat(2, size.height);
    _setColour(3, fromDominant);
    _setColour(7, toDominant);
    _setColour(11, accent);
    shader.setFloat(15, morphT);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_SeaShaderPainter oldDelegate) =>
      time != oldDelegate.time ||
      fromDominant != oldDelegate.fromDominant ||
      toDominant != oldDelegate.toDominant ||
      accent != oldDelegate.accent ||
      morphT != oldDelegate.morphT;
}

/// Fallback painter (architecture §2.1): 4 large blurred
/// radial-gradient blobs drifting on sine paths over the deep base,
/// same colours and drift as design v2's blob sea. Public so tests
/// and the forced-fallback screenshot can inspect it.
class SeaFallbackPainter extends CustomPainter {
  const SeaFallbackPainter({
    required this.time,
    required this.dominant,
    required this.accent,
  });

  /// Drift clock in seconds (frozen under reduce motion).
  final double time;

  /// Currently visible (morph-blended) dominant and accent.
  final Color dominant;
  final Color accent;

  static const Color _base = Color(0xFF0A0A09);

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = _base);

    // Design v2 blob layout, normalised: dominant mass top-left,
    // deep dominant mid-right, accent bottom-right (18%), fixed ivory/neutral/grey-brown
    // fields (25%, never morph), one tiny red droplet (2%). Drift mirrors render.js
    // (sin/cos paths, gentle scale pulse), scaled from 390pt wide.
    final double scale = size.width / 390;
    final Color deep = Color.lerp(dominant, Colors.black, 0.45)!;
    final List<
        ({
          Offset centre,
          double radius,
          Color colour,
          double alpha,
          double phase
        })> blobs = [
      (
        centre: Offset(size.width * 0.08, size.height * 0.10),
        radius: size.shortestSide * 0.72,
        colour: dominant,
        alpha: 0.62,
        phase: 0,
      ),
      (
        centre: Offset(size.width * 0.92, size.height * 0.52),
        radius: size.shortestSide * 0.58,
        colour: deep,
        alpha: 0.55,
        phase: 1.7,
      ),
      (
        centre: Offset(size.width * 0.86, size.height * 0.88),
        radius: size.shortestSide * 0.30,
        colour: accent,
        alpha: 0.50,
        phase: 3.4,
      ),
      // Fixed 25%: ivory / neutral / grey-brown, same on every page,
      // pale soft liquids at low strength over the dark base.
      (
        centre: Offset(size.width * 0.06, size.height * 0.86),
        radius: size.shortestSide * 0.34,
        colour: SeaRecipe.fixedIvory,
        alpha: 0.20,
        phase: 5.1,
      ),
      (
        centre: Offset(size.width * 0.55, size.height * 0.30),
        radius: size.shortestSide * 0.30,
        colour: SeaRecipe.fixedNeutral,
        alpha: 0.16,
        phase: 2.6,
      ),
      (
        centre: Offset(size.width * 0.30, size.height * 0.68),
        radius: size.shortestSide * 0.28,
        colour: SeaRecipe.fixedGreyBrown,
        alpha: 0.22,
        phase: 4.2,
      ),
      // 5% Nintendo Red: one tiny droplet, nothing more.
      (
        centre: Offset(size.width * 0.78, size.height * 0.22),
        radius: size.shortestSide * 0.085,
        colour: SeaRecipe.nintendoRed,
        alpha: 0.92,
        phase: 0.9,
      ),
    ];

    for (final blob in blobs) {
      final Offset centre = blob.centre +
          Offset(
            math.sin(time * 0.32 + blob.phase) * 34 * scale,
            math.cos(time * 0.26 + blob.phase * 1.3) * 30 * scale,
          );
      final double radius =
          blob.radius * (1 + math.sin(time * 0.4 + blob.phase) * 0.13);
      final Rect blobRect = Rect.fromCircle(center: centre, radius: radius);
      final Paint paint = Paint()
        ..shader = RadialGradient(
          colors: [
            blob.colour.withValues(alpha: blob.alpha),
            blob.colour.withValues(alpha: blob.alpha * 0.45),
            blob.colour.withValues(alpha: 0),
          ],
          stops: const [0, 0.45, 0.72],
        ).createShader(blobRect)
        // Design v2 blur(44px) saturate(.72); colours are already
        // pale/desaturated, so blur alone carries the softness.
        ..maskFilter =
            MaskFilter.blur(BlurStyle.normal, math.min(44 * scale, 64));
      canvas.drawCircle(centre, radius, paint);
    }

    // 5% Nintendo Red as a liquid current streaming through the sea,
    // never a drop/badge: wavy soft band dissolving at both ends.
    final double streamY =
        size.height * 0.72 + math.sin(time * 0.22) * 18 * scale;
    final Path redStream = Path()
      ..moveTo(-size.width * 0.05, streamY)
      ..cubicTo(
          size.width * 0.32,
          streamY - size.height * 0.07,
          size.width * 0.58,
          streamY + size.height * 0.06,
          size.width * 1.05,
          streamY - size.height * 0.04);
    canvas.drawPath(
      redStream,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = size.shortestSide * 0.045
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 26 * scale)
        ..shader = LinearGradient(colors: [
          SeaRecipe.nintendoRed.withValues(alpha: 0),
          SeaRecipe.nintendoRed.withValues(alpha: 0.42),
          SeaRecipe.nintendoRed.withValues(alpha: 0),
        ], stops: const [
          0,
          0.55,
          1
        ]).createShader(rect),
    );

    // Soft vignette, as design v2.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.16),
          radius: 0.95,
          colors: [Colors.transparent, Color(0x8C000000)],
          stops: [0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(SeaFallbackPainter oldDelegate) =>
      time != oldDelegate.time ||
      dominant != oldDelegate.dominant ||
      accent != oldDelegate.accent;
}
