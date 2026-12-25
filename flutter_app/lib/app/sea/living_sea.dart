import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../perf/resource_mode.dart';
import '../perf/scroll_activity.dart';
import '../theme/bt_flow_tokens.dart';
import 'cover_colour.dart';

/// LivingSea — Btmus 4.0 design engine (architecture §2).
///
/// One full-screen sea behind the shell. Each page owns a dominant
/// liquid (52%) with fixed ivory/neutral/grey-brown (25%), other
/// palette colours (18%) and a 5% crimson current; changing
/// [LivingSea.page] morphs the sea in place over 650ms
/// easeInOutCubic — old dominant diminishes as the new one becomes,
/// no dip to black, no cut.
///
/// Cover + system inversion (Ahmed, 2026-12-25): when a track with a
/// cover is loaded, [LivingSea.coverColour] carries its dominant
/// colour (extracted once per track by cover_colour.dart) and the
/// sea cross-fades to that colour family — deep/base/highlight
/// relatives, contrast-clamped. A loaded track without a cover gets
/// the Btmus deep-sea field. [LivingSea.brightness] inverts the whole
/// field with the system setting: dark = deep fluid, light = pale
/// muted in-between fluid, never bright white/paper. Motion drifts
/// gently only while [LivingSea.playing]; paused, the sea calms to
/// stillness (colour morphs still complete).
///
/// Renderer: [SeaFallbackPainter] (blurred radial-gradient liquid
/// blobs) currently draws every mode. The fragment shader
/// `assets/shaders/living_sea.frag` is PARKED (see
/// [_LivingSeaState._shaderReady]): it still hard-codes the
/// unconfirmed guessed red and a dark-only base with no cover/pale
/// uniforms, so it must not render until the shader lane replaces
/// the red with the crimson tokens and adds pale/cover support.
/// [LivingSea.forceFallback] pins the fallback for tests/screenshots
/// regardless.

/// Pages that own a sea dominant (architecture §2.2).
/// Playlists/History share the library terracotta family via
/// [SeaPage.videos] / [SeaPage.library] at the call site.
enum SeaPage { home, library, importPage, connect, player, settings, videos }

/// btbg55 — Ahmed's background identity (named 2026-12-17), replacing
/// 85/15: 52% dominant (morphs per page / cover), 25% fixed
/// ivory/neutral/grey-brown that never changes across pages, 18%
/// other palette colours, 5% crimson current. Fixed colours are
/// pale soft liquids at low strength — never a bright paper
/// background, in either system brightness.
abstract final class SeaRecipe {
  static const double dominantWeight = 0.52;
  static const double fixedWeight = 0.25;
  static const double accentWeight = 0.18;

  /// 5% crimson current. The name stays for the btbg55 recipe tests;
  /// [crimsonWeight] is the same weight under its current name.
  static const double redWeight = 0.05;
  static const double crimsonWeight = redWeight;

  static const Color fixedIvory = Color(0xFFFAF9F5);
  static const Color fixedNeutral = Color(0xFFE5E1D6);
  static const Color fixedGreyBrown = Color(0xFF9E9688);

  /// The 5% current: BT V2 crimson accent (visible, never dominant).
  /// This replaces the previously guessed "Nintendo Red",
  /// which was never confirmed by Ahmed and must not be guessed
  /// (removed 2026-12-25). The parked shader asset still contains
  /// the old hex — one more reason it does not render (see header).
  static const Color crimsonAccent = BtFlowColors.crimsonBright;
  static const Color crimsonDeep = BtFlowColors.crimson;

  /// Field floor behind the liquids, per system brightness. Dark is
  /// the Btmus deep-sea token; pale is the muted in-between base of
  /// the deep-sea family derivation — fluid, low-glare, and nowhere
  /// near white/paper.
  static const Color deepBase = BtFlowColors.deepSeaDeep;
  static const Color paleBase = Color(0xFF84A7C0);

  /// Dark and bright modes use different shades of each palette
  /// colour: darker/deeper in dark mode, brighter/paler in bright
  /// mode. Logo/text always opposite the background (white on dark,
  /// black #141413 on light).
  static Color shade(Color colour, Brightness brightness) =>
      brightness == Brightness.dark
          ? Color.lerp(colour, const Color(0xFF0A0A09), 0.18)!
          // Pale shade moves toward the warm neutral, never ivory:
          // brightening toward paper is the look Ahmed rejected.
          : Color.lerp(colour, const Color(0xFFD1C7B3), 0.22)!;

  static Color fixedShade(Color colour, Brightness brightness) =>
      brightness == Brightness.dark
          ? Color.lerp(colour, const Color(0xFF35332E), 0.35)!
          : colour;
}

/// One page's sea colours: [dominant] is the 52% liquid, [accent] the
/// 18% other-palette liquid. Fixed 25% and crimson 5% live in [SeaRecipe]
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
  void retarget(SeaPage page) => retargetColours(page.sea);

  /// Start morphing toward explicit [target] colours (cover family,
  /// deep-sea field, pale inversion) from the colours visible right
  /// now. Retargeting the colours already being approached is a
  /// no-op, so a redundant rebuild never restarts the morph — this
  /// is the cross-fade every sea change travels through, no cuts.
  void retargetColours(SeaDominant target) {
    if (target.dominant == _toDominant && target.accent == _toAccent) return;
    _fromDominant = dominant;
    _fromAccent = accent;
    _toDominant = target.dominant;
    _toAccent = target.accent;
    _t = 0;
  }

  /// Instant swap (reduce motion): settled on [page] immediately.
  void snapTo(SeaPage page) => snapToColours(page.sea);

  /// Instant swap to explicit [target] colours (reduce motion).
  void snapToColours(SeaDominant target) {
    _fromDominant = _toDominant = target.dominant;
    _fromAccent = _toAccent = target.accent;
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
///
/// Defaults preserve the original page-sea behaviour exactly (dark,
/// drifting, page dominant) so existing call sites and goldens are
/// unchanged; the app shell passes the live cover/playing/system
/// brightness values.
class LivingSea extends StatefulWidget {
  const LivingSea({
    super.key,
    required this.page,
    this.forceFallback = false,
    this.coverColour,
    this.hasCurrentTrack = false,
    this.playing = true,
    this.brightness = Brightness.dark,
  });

  final SeaPage page;

  /// Pin the [SeaFallbackPainter] (tests, fallback screenshot,
  /// shader-less builds). The shader is not even loaded.
  final bool forceFallback;

  /// Dominant colour of the current track's cover, extracted once
  /// per track change (cover_colour.dart). Null = no cover colour:
  /// the sea falls back to the deep-sea field when a track is
  /// loaded, or the page dominant when none is.
  final Color? coverColour;

  /// A track is loaded (playing or paused). With no [coverColour]
  /// this selects the Btmus deep-sea field over the page dominant.
  final bool hasCurrentTrack;

  /// Playback is actually playing: the fluid drifts gently. Paused,
  /// drift calms to stillness; colour morphs still complete.
  final bool playing;

  /// System brightness the field inverts with. The shell passes
  /// `MediaQuery.platformBrightnessOf(context)`; dark is the deep
  /// fluid, light the pale muted in-between fluid.
  final Brightness brightness;

  @override
  State<LivingSea> createState() => _LivingSeaState();
}

/// CoverRgb -> Color at the widget boundary (cover_colour.dart is
/// Flutter-free so its maths stays unit-testable).
Color _seaColor(CoverRgb rgb) => Color.fromARGB(255, rgb.r, rgb.g, rgb.b);

CoverRgb _seaRgb(Color colour) => CoverRgb(
      (colour.r * 255).round().clamp(0, 255),
      (colour.g * 255).round().clamp(0, 255),
      (colour.b * 255).round().clamp(0, 255),
    );

class _LivingSeaState extends State<LivingSea>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const String _shaderAsset = 'assets/shaders/living_sea.frag';

  /// The shader is parked: living_sea.frag still hard-codes the
  /// unconfirmed guessed red (removed from Dart 2026-12-25)
  /// and a dark-only base, with no cover/pale uniforms. Rendering it
  /// would keep guessing the red and break the pale inversion, so
  /// the fallback painter draws every mode until the shader lane
  /// updates the .frag to the crimson tokens + pale/cover uniforms.
  /// Flip this (and only this) when that lands.
  static const bool _shaderReady = false;

  /// Drift clock (seconds). Starts composed, not at a symmetric t=0,
  /// so the reduce-motion static frame is a settled sea.
  double _time = 8;

  late final SeaMorph _morph = SeaMorph(widget.page)
    ..snapToColours(_targetColours());

  /// The colours the sea is (or should be) settled on right now:
  /// cover family > deep-sea field (track without cover) > page
  /// dominant, each derived for the current system brightness.
  /// Dark page sea is returned untouched — the btbg55 identity and
  /// every existing golden depend on those exact colours.
  SeaDominant _targetColours() {
    final bool dark = widget.brightness == Brightness.dark;
    final Color? cover = widget.coverColour;
    if (cover != null) {
      final CoverSeaFamily family =
          CoverSeaFamily.derive(_seaRgb(cover), dark: dark);
      return SeaDominant(
        dominant: _seaColor(family.base),
        accent: _seaColor(family.highlight),
      );
    }
    if (widget.hasCurrentTrack) {
      final CoverSeaFamily family = CoverSeaFamily.deepSea(dark: dark);
      return SeaDominant(
        dominant: _seaColor(family.base),
        accent: _seaColor(family.highlight),
      );
    }
    if (dark) return widget.page.sea;
    // Pale page sea: same page hue, inverted into the muted
    // in-between family (never brightened toward paper).
    final CoverSeaFamily family =
        CoverSeaFamily.derive(_seaRgb(widget.page.sea.dominant), dark: false);
    return SeaDominant(
      dominant: _seaColor(family.base),
      accent: _seaColor(family.highlight),
    );
  }

  /// Deep current + field floor for the painter, matching
  /// [_targetColours]' family so blobs sit in their own liquid.
  ({Color base, Color deep}) _fieldColours() {
    final bool dark = widget.brightness == Brightness.dark;
    final Color? cover = widget.coverColour;
    if (cover != null) {
      final CoverSeaFamily family =
          CoverSeaFamily.derive(_seaRgb(cover), dark: dark);
      return (
        base: _seaColor(dark ? family.deep : family.base),
        deep: _seaColor(family.deep),
      );
    }
    if (widget.hasCurrentTrack) {
      final CoverSeaFamily family = CoverSeaFamily.deepSea(dark: dark);
      return (
        base: _seaColor(dark ? family.deep : family.base),
        deep: _seaColor(family.deep),
      );
    }
    if (dark) {
      return (
        // Exact legacy floor: dark page-sea goldens must not move.
        base: const Color(0xFF0A0A09),
        deep: Color.lerp(widget.page.sea.dominant, Colors.black, 0.45)!,
      );
    }
    final CoverSeaFamily family =
        CoverSeaFamily.derive(_seaRgb(widget.page.sea.dominant), dark: false);
    return (base: _seaColor(family.base), deep: _seaColor(family.deep));
  }

  /// Cross-fade (or snap, under reduce motion) to the current
  /// target whenever page/cover/track/brightness changes. The morph
  /// starts from the colours visible right now — no jarring cuts.
  void _syncTarget() {
    if (_reduceMotion || _lowResources) {
      _morph.snapToColours(_targetColours());
    } else {
      _morph.retargetColours(_targetColours());
    }
    _syncTicker();
  }

  final SeaFrameThrottle _throttle = SeaFrameThrottle();
  late final Ticker _ticker;

  Duration? _lastAcceptedElapsed;
  bool _foreground = true;
  bool _reduceMotion = false;
  // 4.2 performance: while the user scrolls a list, the sea's drift (and
  // the shader repaint it costs) pauses instead of competing for frames.
  // A page-morph animation still completes (short, user-initiated).
  bool _scrollPaused = false;

  void _onScrollChanged() {
    final paused = bttScrollActive.value;
    if (paused == _scrollPaused) return;
    _scrollPaused = paused;
    _syncTicker();
  }

  /// Item 16: low-resources freezes the sea entirely — morph snaps,
  /// drift stops, ticker off. One static gradient frame remains.
  bool get _lowResources => BtResourceMode.low.value;

  void _onResourceModeChanged() {
    if (!mounted) return;
    if (_lowResources) _morph.snapToColours(_targetColours());
    _syncTicker();
    setState(() {});
  }

  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  bool _shaderLoading = false;
  bool _shaderFailed = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    WidgetsBinding.instance.addObserver(this);
    bttScrollActive.addListener(_onScrollChanged);
    BtResourceMode.low.addListener(_onResourceModeChanged);
    if (_shaderReady && !widget.forceFallback) unawaited(_loadShader());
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
      if (_reduceMotion) _morph.snapToColours(_targetColours());
    }
    _syncTicker();
  }

  @override
  void didUpdateWidget(LivingSea oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.page != oldWidget.page ||
        widget.coverColour != oldWidget.coverColour ||
        widget.hasCurrentTrack != oldWidget.hasCurrentTrack ||
        widget.brightness != oldWidget.brightness) {
      _syncTarget();
    }
    if (widget.playing != oldWidget.playing) _syncTicker();
    if (_shaderReady && !widget.forceFallback && oldWidget.forceFallback) {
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
    // Drift runs only while playing (paused = calm stillness);
    // a colour morph always completes, even paused or scrolling.
    final bool shouldRun = _foreground &&
        !_reduceMotion &&
        !_lowResources &&
        (_morph.isMorphing || (widget.playing && !_scrollPaused));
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
    // Paused: colours cross-fade but the fluid itself stays still.
    if (widget.playing) _time += dtSeconds;
    _morph.advance(Duration(microseconds: (dtSeconds * 1e6).round()));
    setState(() {});
    // Morph finished while paused/scrolling: stop burning frames.
    if (!_morph.isMorphing) _syncTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    bttScrollActive.removeListener(_onScrollChanged);
    BtResourceMode.low.removeListener(_onResourceModeChanged);
    _ticker.dispose();
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui.FragmentShader? shader =
        (_shaderReady && !widget.forceFallback) ? _shader : null;
    final ({Color base, Color deep}) field = _fieldColours();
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
            baseColour: field.base,
            deepColour: field.deep,
            brightness: widget.brightness,
          );
    // Half-resolution raster: the sea is soft domain-warped noise with
    // no sharp detail, so painting it at 50% and scaling up is visually
    // identical but quarters the fragment-shader fill cost — the main
    // GPU load on iPhone XS Max (A12, 3x DPR full-screen shader).
    return RepaintBoundary(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
                return SizedBox.expand(child: CustomPaint(painter: painter));
              }
              return Transform.scale(
                scale: 2,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: w / 2,
                  height: h / 2,
                  child: CustomPaint(painter: painter),
                ),
              );
            },
          ),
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
    this.baseColour = const Color(0xFF0A0A09),
    this.deepColour,
    this.brightness = Brightness.dark,
  });

  /// Drift clock in seconds (frozen under reduce motion / paused).
  final double time;

  /// Currently visible (morph-blended) dominant and accent.
  final Color dominant;
  final Color accent;

  /// Field floor the liquids float in: deep current in dark mode,
  /// pale in-between base in light mode. Never plain black/white
  /// once a cover/track/pale family is active.
  final Color baseColour;

  /// Deep relative of the dominant (mid-right current). Null derives
  /// it from [dominant] exactly as the original painter did.
  final Color? deepColour;

  /// System brightness: pale mode softens the fixed ivory liquids,
  /// the crimson current and the vignette so nothing glares.
  final Brightness brightness;

  bool get _pale => brightness == Brightness.light;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = baseColour);

    // Design v2 blob layout, normalised: dominant mass top-left,
    // deep dominant mid-right, accent bottom-right (18%), fixed
    // ivory/neutral/grey-brown fields (25%, never morph), one tiny
    // crimson droplet. Drift mirrors render.js
    // (sin/cos paths, gentle scale pulse), scaled from 390pt wide.
    final double scale = size.width / 390;
    final Color deep = deepColour ?? Color.lerp(dominant, Colors.black, 0.45)!;
    // Pale mode: fixed ivory liquids would glare over a pale field,
    // so they whisper instead; the crimson stays visible, softer.
    final double fixedScale = _pale ? 0.45 : 1.0;
    final double crimsonAlpha = _pale ? 0.55 : 0.92;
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
        alpha: 0.20 * fixedScale,
        phase: 5.1,
      ),
      (
        centre: Offset(size.width * 0.55, size.height * 0.30),
        radius: size.shortestSide * 0.30,
        colour: SeaRecipe.fixedNeutral,
        alpha: 0.16 * fixedScale,
        phase: 2.6,
      ),
      (
        centre: Offset(size.width * 0.30, size.height * 0.68),
        radius: size.shortestSide * 0.28,
        colour: SeaRecipe.fixedGreyBrown,
        alpha: 0.22 * fixedScale,
        phase: 4.2,
      ),
      // 5% crimson: one tiny droplet, nothing more.
      (
        centre: Offset(size.width * 0.78, size.height * 0.22),
        radius: size.shortestSide * 0.085,
        colour: SeaRecipe.crimsonAccent,
        alpha: crimsonAlpha,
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
      // Crash/perf audit 2026-12-25 (items 6/11, stability over
      // richness): NO MaskFilter.blur here. Seven full-screen blurred
      // blobs repainted at 20fps while playing was the sea's main
      // GPU/heat cost (each blur is an offscreen pass). The radial
      // gradient already fades to transparent; widening its falloff
      // to the rim carries the same softness for free.
      final Paint paint = Paint()
        ..shader = RadialGradient(
          colors: [
            blob.colour.withValues(alpha: blob.alpha),
            blob.colour.withValues(alpha: blob.alpha * 0.5),
            blob.colour.withValues(alpha: blob.alpha * 0.16),
            blob.colour.withValues(alpha: 0),
          ],
          stops: const [0, 0.42, 0.72, 1],
        ).createShader(blobRect);
      canvas.drawCircle(centre, radius, paint);
    }

    // 5% crimson as a liquid current streaming through the sea,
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
        // No mask blur (see blob note above): the linear gradient's
        // transparent ends dissolve the stream.
        ..shader = LinearGradient(colors: [
          SeaRecipe.crimsonAccent.withValues(alpha: 0),
          SeaRecipe.crimsonAccent.withValues(alpha: _pale ? 0.26 : 0.42),
          SeaRecipe.crimsonAccent.withValues(alpha: 0),
        ], stops: const [
          0,
          0.55,
          1
        ]).createShader(rect),
    );

    // Soft vignette, as design v2. Pale mode vignettes in deep ink
    // at a fraction of the strength — a black vignette would muddy
    // the pale fluid back toward grey.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.16),
          radius: 0.95,
          colors: [
            Colors.transparent,
            _pale ? const Color(0x2E052138) : const Color(0x8C000000),
          ],
          stops: const [0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(SeaFallbackPainter oldDelegate) =>
      time != oldDelegate.time ||
      dominant != oldDelegate.dominant ||
      accent != oldDelegate.accent ||
      baseColour != oldDelegate.baseColour ||
      deepColour != oldDelegate.deepColour ||
      brightness != oldDelegate.brightness;
}
