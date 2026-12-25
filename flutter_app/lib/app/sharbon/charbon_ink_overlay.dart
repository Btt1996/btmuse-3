import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../perf/resource_mode.dart';

/// Charbon ink (Attempt 3) — Ahmed audit 2026-12-25, items 8 + 17.
/// Persepolis-style black silhouette living on the app screens:
/// nothing under him (no circle, no bubble, no frame), the screen is
/// his ground. He walks the whole 2D screen area (left-right and
/// down-top), enters/leaves from any edge, reappears on other sides,
/// peeks head-only hide-and-seek, grooms, plays with his tail and
/// jumps while a song plays. Touched awake he walks freely to an
/// edge, leaves, and returns somewhere else; touched asleep he
/// glares angry, then settles.
///
/// Art: 360x300 transparent frames at 24 fps, anchor (180,276),
/// faces right, mirrored for left. Walk translate 2.462 canvas px
/// per frame so paws never slide (horizontal component).
///
/// PERF (item 11, top crash priority): the 17 atlas sheets are
/// 2880 px wide and up to 7500 px tall — decoding all of them (the
/// old behaviour) is ~613 MB of RGBA. Now ONLY the active
/// behaviour's sheet is decoded, capped to the on-screen size, and
/// the previous sheet is disposed on every switch. Ticker pauses
/// when the app is backgrounded, in low-resources mode
/// ([BtResourceMode.low]: one static sitting pose, no ticker), and
/// under reduced-motion. Hit-testing covers only Charbon's body
/// box; the rest of the overlay never intercepts touches.

// ---------------------------------------------------------------------------
// Shared contract for slices B/C (player) — set these, Charbon reacts.
// ---------------------------------------------------------------------------

/// Extra size multiplier for the current surface. 1.0 = normal
/// screens. The player slice should set ~0.65 while the fullscreen
/// player is open (Ahmed item 17: "inside player smaller") and back
/// to 1.0 on close.
final ValueNotifier<double> charbonContextScale = ValueNotifier<double>(1);

/// True while a song is playing. While true Charbon favours
/// activities (groom, tail-play, jump) and does not sleep. Wire
/// from `isPlayingProvider`.
final ValueNotifier<bool> charbonSongPlaying = ValueNotifier<bool>(false);

class CharbonInkOverlay extends StatefulWidget {
  const CharbonInkOverlay({super.key, this.sizeScale = 1});

  /// User/settings size multiplier (SharbonModSettings.sizeScale).
  /// Multiplied by [charbonContextScale].
  final double sizeScale;

  @override
  State<CharbonInkOverlay> createState() => _CharbonInkOverlayState();
}

class _Clip {
  _Clip(this.image, this.frames, this.loop);
  final ui.Image image;
  final List<Rect> frames; // already scaled to the decoded sheet size
  final bool loop;
}

class _Meta {
  _Meta(this.rawFrames, this.loop);
  final List<Rect> rawFrames; // in original 2880-wide sheet coordinates
  final bool loop;
}

enum _Edge { left, right, top, bottom }

enum _Phase {
  enterSide,
  enterTop,
  enterBottom, // walk clip, climbing up from below the bottom edge
  walk,
  fleeWalk, // walk clip, heading for an edge after being touched
  walkToSit,
  sit,
  sitToGroom,
  groom,
  groomToSit,
  tailPlay, // composed: groom clip + facing flips + small hops
  jump, // composed: sit_to_walk clip on a parabolic arc
  sitToSleep,
  sleep,
  sleepToSit,
  sleepToAngry,
  angry,
  angryToSleep,
  sitToWalk,
  leaveSide,
  leaveBottom,
  leaveTop, // walk clip, climbing off the top edge
  peek, // head-only hide-and-seek at an edge (sit_idle, slow)
  held, // dragged by Ahmed: resisting/upset (angry clip)
  gone,
}

/// Phase -> atlas sheet name. Every name verified present in
/// assets/charbon_ink/ (17 sheets). There is NO jump or tail-play
/// sheet; those behaviours are composed from existing clips.
const _clipFor = <_Phase, String>{
  _Phase.enterSide: 'enter_side',
  _Phase.enterTop: 'enter_top',
  _Phase.enterBottom: 'walk',
  _Phase.walk: 'walk',
  _Phase.fleeWalk: 'walk',
  _Phase.walkToSit: 'walk_to_sit',
  _Phase.sit: 'sit_idle',
  _Phase.sitToGroom: 'sit_to_groom',
  _Phase.groom: 'groom',
  _Phase.groomToSit: 'groom_to_sit',
  _Phase.tailPlay: 'groom',
  _Phase.jump: 'sit_to_walk',
  _Phase.sitToSleep: 'sit_to_sleep',
  _Phase.sleep: 'sleep',
  _Phase.sleepToSit: 'sleep_to_sit',
  _Phase.sleepToAngry: 'sleep_to_angry',
  _Phase.angry: 'angry_hold',
  _Phase.angryToSleep: 'angry_to_sleep',
  _Phase.sitToWalk: 'sit_to_walk',
  _Phase.leaveSide: 'leave_side',
  _Phase.leaveBottom: 'leave_bottom',
  _Phase.leaveTop: 'walk',
  _Phase.peek: 'sit_idle',
  _Phase.held: 'angry_hold',
};

class _CharbonInkOverlayState extends State<CharbonInkOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _fps = 24.0;
  static const _canvasW = 360.0;
  static const _sheetW = 2880.0; // 8 frames of 360
  static const _walkPxPerFrame = 2.462; // canvas px, per artist README
  // Ahmed item 8: 20% smaller than the previous 150.
  static const _baseW = 120.0;

  final _rand = math.Random();
  final Map<String, _Meta> _meta = {}; // JSON only, tiny

  Ticker? _ticker;
  Duration _last = Duration.zero;
  double _frameAcc = 0;
  int _frame = 0;

  _Phase _phase = _Phase.gone;
  String? _activeClipName;
  _Clip? _clip;
  bool _loading = false;
  int _loadGen = 0;
  double _phaseTime = 0;
  double _phaseBudget = 0;

  Offset _pos = const Offset(-400, -400); // box top-left, logical px
  Offset _vel = Offset.zero; // unit heading while walking
  double _headingTimer = 0;
  bool _facingRight = true;
  _Edge _exitEdge = _Edge.left;
  _Edge _peekEdge = _Edge.left;
  bool _fleeAfterSitToWalk = false;
  double _jumpDy = 0;
  double _bobDy = 0;
  double _tilt = 0;
  double _flipTimer = 0;

  Size _screen = Size.zero;
  double _dpr = 2;
  bool _reducedMotion = false;
  bool _backgrounded = false;

  double get _displayW =>
      _baseW *
      widget.sizeScale.clamp(0.6, 1.8) *
      charbonContextScale.value.clamp(0.4, 1.2);
  double get _displayH => _displayW * 300 / _canvasW;
  double get _scale => _displayW / _canvasW;
  double get _walkSpeed => _walkPxPerFrame * _scale * _fps; // logical px/s
  bool get _low => BtResourceMode.low.value;
  bool get _frozen => _low || _reducedMotion;

  // Anchor (feet) bounds: the whole screen area is his ground.
  double get _minX => -_displayW * 0.45;
  double get _maxX => _screen.width - _displayW * 0.55;
  double get _minAnchorY => _screen.height * 0.16;
  double get _maxAnchorY => _screen.height * 0.985;
  double get _anchorY => _pos.dy + _displayH * (276 / 300);

  // U12 zones, exact from Ahmed's marked screenshot 2026-12-25:
  // RED = perimeter frame lane just inside the edges (top under
  // header, left/right edges, bottom above mini-player), walk ONLY
  // there; BLACK hatched = entire central content, never walk
  // there; BLUE circles = rest/stop corners.
  Offset get _centre => Offset(_pos.dx + _displayW / 2, _anchorY);
  bool get _inBlackZone {
    if (_screen == Size.zero) return false;
    final c = _centre;
    return c.dx > _screen.width * 0.13 &&
        c.dx < _screen.width * 0.89 &&
        c.dy > _screen.height * 0.15 &&
        c.dy < _screen.height * 0.79;
  }

  bool get _inRestZone {
    if (_screen == Size.zero) return false;
    final c = _centre;
    final r = _screen.width * 0.24;
    for (final corner in [
      Offset(_screen.width * 0.07, _screen.height * 0.13),
      Offset(_screen.width * 0.93, _screen.height * 0.15),
      Offset(_screen.width * 0.13, _screen.height * 0.78),
      Offset(_screen.width * 0.90, _screen.height * 0.78),
      Offset(_screen.width * 0.97, _screen.height * 0.91),
    ]) {
      if ((c - corner).distance <= r) return true;
    }
    return false;
  }

  /// Steer out of the black zone toward the nearest perimeter lane.
  void _steerOutOfBlack() {
    if (!_inBlackZone) return;
    final c = _centre;
    final dl = c.dx - _screen.width * 0.13;
    final dr = _screen.width * 0.89 - c.dx;
    final dtp = c.dy - _screen.height * 0.15;
    final db = _screen.height * 0.79 - c.dy;
    final m = [dl, dr, dtp, db].reduce(math.min);
    _vel = m == dl
        ? const Offset(-1, 0.1)
        : m == dr
            ? const Offset(1, 0.1)
            : m == dtp
                ? Offset(_facingRight ? 0.3 : -0.3, -1)
                : Offset(_facingRight ? 0.3 : -0.3, 1);
    final l = _vel.distance;
    if (l > 0) _vel = _vel / l;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BtResourceMode.low.addListener(_onModeChanged);
    charbonContextScale.addListener(_onContextScale);
    _ticker = createTicker(_tick);
    // First-frame interactivity first (Ahmed 2026-12-25): Charbon's
    // base64 sheet decode waits until the shell is touchable.
    Timer(const Duration(seconds: 2), () {
      if (mounted) _start();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _screen = MediaQuery.sizeOf(context);
    _dpr = MediaQuery.devicePixelRatioOf(context);
    _syncTicker();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _backgrounded = state != AppLifecycleState.resumed;
    _syncTicker();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BtResourceMode.low.removeListener(_onModeChanged);
    charbonContextScale.removeListener(_onContextScale);
    _ticker?.dispose();
    _clip?.image.dispose();
    _clip = null;
    super.dispose();
  }

  void _syncTicker() {
    final t = _ticker;
    if (t == null) return;
    final shouldRun = !_backgrounded && !_frozen && _clip != null;
    if (shouldRun && !t.isActive) {
      _last = Duration.zero;
      t.start();
    } else if (!shouldRun && t.isActive) {
      t.stop();
    }
  }

  void _onContextScale() {
    if (!mounted) return;
    _clampPos();
    setState(() {});
  }

  void _onModeChanged() {
    if (!mounted) return;
    if (_frozen) {
      _showStaticSit();
    } else if (_phase == _Phase.sit && _clip != null) {
      _activate(_Phase.sit, budget: 3 + _rand.nextDouble() * 4);
    }
    _syncTicker();
  }

  Future<void> _start() async {
    if (_frozen) {
      await _showStaticSit();
      return;
    }
    _enter(from: _Edge.left, first: true);
  }

  /// Low-resources / reduced-motion: one simple static sitting pose,
  /// ticker paused, only the sit_idle sheet decoded (small cap).
  Future<void> _showStaticSit() async {
    _phase = _Phase.sit;
    _jumpDy = 0;
    _bobDy = 0;
    _tilt = 0;
    if (_screen != Size.zero &&
        (_pos.dx < 0 || _pos.dx > _screen.width - _displayW)) {
      _pos = Offset(16, _screen.height * 0.8 - _displayH * (276 / 300));
    }
    await _activate(_Phase.sit, budget: double.infinity);
    if (mounted) setState(() => _frame = 40);
    _syncTicker();
  }

  // -------------------------------------------------------------------------
  // Lazy atlas loading: one sheet decoded at a time, size-capped.
  // -------------------------------------------------------------------------

  Future<_Meta?> _loadMeta(String name) async {
    final cached = _meta[name];
    if (cached != null) return cached;
    try {
      final jsonStr =
          await rootBundle.loadString('assets/charbon_ink/$name.json');
      final data = jsonDecode(jsonStr) as Map<String, dynamic>;
      final frames = (data['frames'] as List)
          .map((f) => Rect.fromLTWH(
                (f['x'] as num).toDouble(),
                (f['y'] as num).toDouble(),
                (f['w'] as num).toDouble(),
                (f['h'] as num).toDouble(),
              ))
          .toList();
      final meta = _Meta(frames, data['loop'] == true);
      _meta[name] = meta;
      return meta;
    } catch (_) {
      return null;
    }
  }

  Future<_Clip?> _decode(String name) async {
    final meta = await _loadMeta(name);
    if (meta == null) return null;
    try {
      final key = 'assets/charbon_ink/$name.png';
      // Binary PNGs cannot travel through the text snapshot push, so
      // the repo carries ci/charbon_ink/*.png.b64; CI may decode them
      // into assets, otherwise decode the base64 asset at runtime.
      Uint8List pngBytes;
      try {
        pngBytes = (await rootBundle.load(key)).buffer.asUint8List();
        rootBundle.evict(key);
      } catch (_) {
        final b64 = await rootBundle.loadString('ci/charbon_ink/$name.png.b64');
        pngBytes = base64Decode(b64.replaceAll(RegExp(r'\s'), ''));
        rootBundle.evict('ci/charbon_ink/$name.png.b64');
      }
      // Cap decode to what is actually on screen: one frame needs at
      // most _displayW*dpr px; sheet is 8 frames wide. Low mode
      // decodes smaller still. Never decode at native 2880.
      final frameTarget = _low
          ? 128.0
          : (_baseW * widget.sizeScale.clamp(0.6, 1.8) * _dpr)
              .clamp(160.0, 300.0);
      final codec = await ui.instantiateImageCodec(
        pngBytes,
        targetWidth: (frameTarget * 8).round(),
      );
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      final s = image.width / _sheetW;
      final frames = meta.rawFrames
          .map((r) => Rect.fromLTWH(
              r.left * s, r.top * s, r.width * s, r.height * s))
          .toList();
      return _Clip(image, frames, meta.loop);
    } catch (_) {
      return null;
    }
  }

  /// Switch phase, decoding its sheet first if needed. While the
  /// sheet loads the current frame simply holds (a few tens of ms);
  /// the previous sheet is disposed as soon as the new one is in.
  Future<void> _activate(_Phase p, {double budget = 0}) async {
    final name = _clipFor[p];
    if (name == null) {
      _phase = p;
      _frame = 0;
      _phaseTime = 0;
      _phaseBudget = budget;
      return;
    }
    if (name == _activeClipName && _clip != null) {
      _phase = p;
      _frame = 0;
      _frameAcc = 0;
      _phaseTime = 0;
      _phaseBudget = budget;
      if (mounted) setState(() {});
      return;
    }
    final gen = ++_loadGen;
    _loading = true;
    final clip = await _decode(name);
    if (!mounted || gen != _loadGen) {
      clip?.image.dispose();
      return;
    }
    _loading = false;
    if (clip == null) {
      // Missing sheet: never get stuck — fall back to sitting.
      if (p != _Phase.sit) {
        unawaited(_activate(_Phase.sit, budget: 4));
      }
      return;
    }
    _clip?.image.dispose();
    _clip = clip;
    _activeClipName = name;
    _phase = p;
    _frame = 0;
    _frameAcc = 0;
    _phaseTime = 0;
    _phaseBudget = budget;
    _syncTicker();
    if (mounted) setState(() {});
  }

  // -------------------------------------------------------------------------
  // Behaviour
  // -------------------------------------------------------------------------

  void _clampPos() {
    if (_screen == Size.zero) return;
    _pos = Offset(
      _pos.dx.clamp(_minX, math.max(_minX, _maxX)),
      (_anchorY.clamp(_minAnchorY, _maxAnchorY)) -
          _displayH * (276 / 300),
    );
  }

  Offset _randomHeading({bool biasHorizontal = true}) {
    // Mostly horizontal, sometimes steep: he walks down-top too.
    final steep = _rand.nextDouble() < 0.3;
    final angle = steep
        ? (_rand.nextBool() ? 1 : -1) *
            (math.pi / 2 + (_rand.nextDouble() - 0.5) * 0.9)
        : (_rand.nextDouble() - 0.5) * (biasHorizontal ? 1.1 : 2.2);
    final dir = _rand.nextBool() ? 1.0 : -1.0;
    return Offset(dir * math.cos(angle), math.sin(angle));
  }

  void _enter({required _Edge from, bool first = false}) {
    _jumpDy = 0;
    _bobDy = 0;
    _tilt = 0;
    final anchorFrac = 0.3 + _rand.nextDouble() * 0.62;
    switch (from) {
      case _Edge.left:
        _facingRight = true;
        _pos = Offset(0, _screen.height * anchorFrac - _displayH * 0.92);
        _vel = const Offset(1, 0.15);
        unawaited(_activate(_Phase.enterSide));
      case _Edge.right:
        _facingRight = false;
        _pos = Offset(_screen.width - _displayW,
            _screen.height * anchorFrac - _displayH * 0.92);
        _vel = const Offset(-1, 0.15);
        unawaited(_activate(_Phase.enterSide));
      case _Edge.top:
        _facingRight = _rand.nextBool();
        _pos = Offset(
          _rand.nextDouble() * math.max(0, _screen.width - _displayW),
          -_displayH * 0.1,
        );
        _vel = Offset(_facingRight ? 0.4 : -0.4, 1);
        unawaited(_activate(_Phase.enterTop));
      case _Edge.bottom:
        _facingRight = _rand.nextBool();
        _pos = Offset(
          _rand.nextDouble() * math.max(0, _screen.width - _displayW),
          _screen.height, // fully below, climbs up
        );
        _vel = Offset(_facingRight ? 0.25 : -0.25, -1);
        unawaited(
            _activate(_Phase.enterBottom, budget: 2.5 + _rand.nextDouble() * 2));
    }
    if (mounted) setState(() {});
  }

  _Edge _otherEdge(_Edge avoid) {
    final options = _Edge.values.where((e) => e != avoid).toList();
    return options[_rand.nextInt(options.length)];
  }

  void _startPeek() {
    _peekEdge = _otherEdge(_exitEdge);
    _jumpDy = 0;
    _tilt = 0;
    final anchorFrac = 0.25 + _rand.nextDouble() * 0.65;
    switch (_peekEdge) {
      case _Edge.left: // head + chest around the left edge
        _facingRight = true;
        _pos = Offset(-_displayW * 0.58,
            _screen.height * anchorFrac - _displayH * 0.92);
      case _Edge.right:
        _facingRight = false;
        _pos = Offset(_screen.width - _displayW * 0.42,
            _screen.height * anchorFrac - _displayH * 0.92);
      case _Edge.bottom: // ears + head over the bottom edge
        _facingRight = _rand.nextBool();
        _pos = Offset(
          _rand.nextDouble() * math.max(0, _screen.width - _displayW),
          _screen.height - _displayH * 0.42,
        );
      case _Edge.top: // head hanging down from the top (rotated)
        _facingRight = _rand.nextBool();
        _pos = Offset(
          _rand.nextDouble() * math.max(0, _screen.width - _displayW),
          -_displayH * 0.58,
        );
    }
    unawaited(_activate(_Phase.peek, budget: 3.5 + _rand.nextDouble() * 3));
    if (mounted) setState(() {});
  }

  void _goGone({double minDelay = 5, double span = 9}) {
    _phase = _Phase.gone;
    _phaseTime = 0;
    _phaseBudget = minDelay + _rand.nextDouble() * span;
    _jumpDy = 0;
    _bobDy = 0;
    _tilt = 0;
    if (mounted) setState(() {});
  }

  void _decideAfterWalk() {
    final playing = charbonSongPlaying.value;
    final r = _rand.nextDouble();
    if (playing && r < 0.18) {
      _startJump();
    } else if (r < 0.55 && _inRestZone) {
      unawaited(_activate(_Phase.walkToSit));
    } else if (r < 0.72) {
      _startFlee(); // heads for an edge, leaves, returns elsewhere
    } else {
      _vel = _randomHeading();
      unawaited(_activate(_Phase.walk, budget: 3 + _rand.nextDouble() * 6));
    }
  }

  void _decideAfterSit() {
    final playing = charbonSongPlaying.value;
    final r = _rand.nextDouble();
    if (playing) {
      // Song playing: activities, no sleep (item 17).
      if (r < 0.35) {
        unawaited(_activate(_Phase.sitToGroom));
      } else if (r < 0.6) {
        _startTailPlay();
      } else if (r < 0.8) {
        _startJump();
      } else {
        _vel = _randomHeading();
        unawaited(_activate(_Phase.sitToWalk));
      }
    } else if (r < 0.3) {
      unawaited(_activate(_Phase.sitToGroom));
    } else if (r < 0.55) {
      unawaited(_activate(_Phase.sitToSleep));
    } else if (r < 0.7) {
      _startTailPlay();
    } else {
      _vel = _randomHeading();
      unawaited(_activate(_Phase.sitToWalk));
    }
  }

  void _startTailPlay() {
    _flipTimer = 0;
    unawaited(_activate(_Phase.tailPlay, budget: 4 + _rand.nextDouble() * 4));
  }

  void _startJump() {
    // Composed jump: sit_to_walk frames on a parabolic arc, landing
    // into walk_to_sit. No jump sheet exists in the atlas set.
    if (_vel == Offset.zero) {
      _vel = Offset(_facingRight ? 1 : -1, 0.2);
    }
    _facingRight = _vel.dx >= 0;
    unawaited(_activate(_Phase.jump));
  }

  /// Touch while awake (item 8): walk freely to an edge, leave,
  /// return in another place.
  void _startFlee() {
    // Pick an edge: nearest usually, sometimes a farther one — he
    // walks freely, not on rails.
    final distances = <_Edge, double>{
      _Edge.left: _pos.dx - _minX,
      _Edge.right: _maxX - _pos.dx,
      _Edge.top: _anchorY - _minAnchorY,
      _Edge.bottom: _maxAnchorY - _anchorY,
    };
    final sorted = distances.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    _exitEdge =
        _rand.nextDouble() < 0.7 ? sorted.first.key : sorted[_rand.nextInt(3)].key;
    final target = switch (_exitEdge) {
      _Edge.left => Offset(_minX, _pos.dy),
      _Edge.right => Offset(_maxX, _pos.dy),
      _Edge.top => Offset(_pos.dx, _minAnchorY - _displayH * 0.92),
      _Edge.bottom => Offset(_pos.dx, _maxAnchorY - _displayH * 0.92),
    };
    final delta = target - _pos;
    final len = delta.distance;
    _vel = len < 1 ? const Offset(1, 0) : delta / len;
    _facingRight = _vel.dx >= 0;
    unawaited(_activate(_Phase.fleeWalk));
  }

  void _beginLeave() {
    switch (_exitEdge) {
      case _Edge.left:
        _facingRight = false;
        _pos = Offset(0, _pos.dy);
        unawaited(_activate(_Phase.leaveSide));
      case _Edge.right:
        _facingRight = true;
        _pos = Offset(_screen.width - _displayW, _pos.dy);
        unawaited(_activate(_Phase.leaveSide));
      case _Edge.bottom:
        _pos = Offset(_pos.dx, _screen.height - _displayH * 0.92);
        unawaited(_activate(_Phase.leaveBottom));
      case _Edge.top:
        unawaited(_activate(_Phase.leaveTop));
    }
  }

  void _onTap() {
    if (_frozen || _loading) return;
    switch (_phase) {
      case _Phase.sleep:
      case _Phase.sitToSleep:
        unawaited(_activate(_Phase.sleepToAngry)); // why did you touch me
      case _Phase.angry:
      case _Phase.sleepToAngry:
      case _Phase.angryToSleep:
      case _Phase.gone:
      case _Phase.leaveSide:
      case _Phase.leaveBottom:
      case _Phase.leaveTop:
      case _Phase.fleeWalk:
      case _Phase.held:
        break; // already reacting / leaving
      case _Phase.peek:
        _enter(from: _peekEdge); // caught! darts in
      case _Phase.sit:
      case _Phase.groom:
      case _Phase.tailPlay:
        _fleeAfterSitToWalk = true;
        unawaited(_activate(_Phase.sitToWalk));
      case _Phase.walk:
      case _Phase.jump:
      case _Phase.enterSide:
      case _Phase.enterTop:
      case _Phase.enterBottom:
      case _Phase.walkToSit:
      case _Phase.sitToGroom:
      case _Phase.groomToSit:
      case _Phase.sleepToSit:
      case _Phase.sitToWalk:
        _jumpDy = 0;
        _startFlee();
    }
  }

  // -------------------------------------------------------------------------
  // Tick
  // -------------------------------------------------------------------------

  void _tick(Duration elapsed) {
    if (_backgrounded || _frozen) return;
    final dt = _last == Duration.zero
        ? 0.0
        : (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    if (dt <= 0 || dt > 0.25) return;
    _phaseTime += dt;

    if (_phase == _Phase.gone) {
      if (_phaseTime >= _phaseBudget) {
        // Return somewhere else: enter from another side, or peek.
        if (_rand.nextDouble() < 0.3) {
          _startPeek();
        } else {
          _enter(from: _otherEdge(_exitEdge));
        }
      }
      return;
    }
    if (_loading || _clip == null) return; // hold current frame

    // Frame advance (peek plays at half speed: slow hide-and-seek).
    final fps = _phase == _Phase.peek ? _fps / 2 : _fps;
    _frameAcc += dt * fps;
    var advanced = false;
    while (_frameAcc >= 1) {
      _frameAcc -= 1;
      _advanceFrame();
      advanced = true;
      if (_loading) break;
    }

    _move(dt);
    if ((advanced || _isMoving) && mounted) setState(() {});
  }

  bool get _isMoving =>
      _phase == _Phase.walk ||
      _phase == _Phase.fleeWalk ||
      _phase == _Phase.enterBottom ||
      _phase == _Phase.leaveTop ||
      _phase == _Phase.jump ||
      _phase == _Phase.tailPlay ||
      _phase == _Phase.peek;

  void _move(double dt) {
    switch (_phase) {
      case _Phase.walk:
      case _Phase.fleeWalk:
        final speed = _walkSpeed * (_phase == _Phase.fleeWalk ? 2.1 : 1);
        _pos += _vel * speed * dt;
        _facingRight = _vel.dx >= 0;
        // Slight body tilt when climbing/descending.
        _tilt = (_vel.dy * 0.1).clamp(-0.12, 0.12) *
            (_facingRight ? 1 : -1);
        if (_phase == _Phase.fleeWalk) {
          final reached = switch (_exitEdge) {
            _Edge.left => _pos.dx <= _minX + 2,
            _Edge.right => _pos.dx >= _maxX - 2,
            _Edge.top => _anchorY <= _minAnchorY + 2,
            _Edge.bottom => _anchorY >= _maxAnchorY - 2,
          };
          if (reached) _beginLeave();
        } else {
          // Bounce off the ground bounds, wander to a new heading.
          if (_pos.dx < _minX) {
            _pos = Offset(_minX, _pos.dy);
            _vel = Offset(_vel.dx.abs(), _vel.dy);
          } else if (_pos.dx > _maxX) {
            _pos = Offset(_maxX, _pos.dy);
            _vel = Offset(-_vel.dx.abs(), _vel.dy);
          }
          if (_anchorY < _minAnchorY) {
            _pos = Offset(
                _pos.dx, _minAnchorY - _displayH * (276 / 300));
            _vel = Offset(_vel.dx, _vel.dy.abs());
          } else if (_anchorY > _maxAnchorY) {
            _pos = Offset(
                _pos.dx, _maxAnchorY - _displayH * (276 / 300));
            _vel = Offset(_vel.dx, -_vel.dy.abs());
          }
          _steerOutOfBlack(); // U12: never walk the black centre
          _headingTimer += dt;
          if (_headingTimer > 2.5 + _rand.nextDouble() * 2.5) {
            _headingTimer = 0;
            if (_rand.nextDouble() < 0.6) _vel = _randomHeading();
          }
          if (_phaseTime >= _phaseBudget) _decideAfterWalk();
        }
      case _Phase.enterBottom:
        _pos += _vel * _walkSpeed * 1.4 * dt;
        _facingRight = _vel.dx >= 0;
        if (_phaseTime >= _phaseBudget ||
            _anchorY <= _screen.height * 0.88) {
          _clampPos();
          _vel = _randomHeading();
          unawaited(
              _activate(_Phase.walk, budget: 4 + _rand.nextDouble() * 6));
        }
      case _Phase.leaveTop:
        _pos += Offset(_vel.dx * 0.3, -1) * _walkSpeed * 1.6 * dt;
        if (_pos.dy + _displayH < 0) _goGone();
      case _Phase.jump:
        final clip = _clip;
        final total = clip == null ? 1.5 : clip.frames.length / _fps;
        final t = (_phaseTime / total).clamp(0.0, 1.0);
        _jumpDy = -math.sin(t * math.pi) * _displayH * 0.85;
        _pos += Offset(_vel.dx, _vel.dy * 0.4) * _walkSpeed * 2.4 * dt;
        _clampPos();
      case _Phase.tailPlay:
        // Chasing his own tail: flip facing, small hops in a circle.
        _flipTimer += dt;
        if (_flipTimer > 1.1) {
          _flipTimer = 0;
          _facingRight = !_facingRight;
        }
        _bobDy = -math.sin(_phaseTime * 7).abs() * _displayH * 0.06;
        _tilt = math.sin(_phaseTime * 3.5) * 0.1;
      case _Phase.peek:
        _bobDy = math.sin(_phaseTime * 1.6) * 3;
        if (_phaseTime >= _phaseBudget) {
          _bobDy = 0;
          if (_rand.nextDouble() < 0.5) {
            _enter(from: _peekEdge);
          } else {
            _exitEdge = _peekEdge;
            _goGone(minDelay: 3, span: 6);
          }
        }
      case _Phase.held:
        break; // drag owns pos/tilt (U13)
      default:
        _tilt = 0;
        _bobDy = 0;
    }
  }

  void _advanceFrame() {
    final clip = _clip;
    if (clip == null) return;
    _frame++;
    if (_frame < clip.frames.length) return;

    // Budgeted loops wrap until their time is up.
    final budgetedLoop = _phase == _Phase.sit ||
        _phase == _Phase.groom ||
        _phase == _Phase.tailPlay ||
        _phase == _Phase.peek ||
        _phase == _Phase.walk ||
        _phase == _Phase.fleeWalk ||
        _phase == _Phase.enterBottom ||
        _phase == _Phase.leaveTop;
    final movementDriven = _phase == _Phase.walk ||
        _phase == _Phase.fleeWalk ||
        _phase == _Phase.enterBottom ||
        _phase == _Phase.leaveTop ||
        _phase == _Phase.peek; // peek budget handled in _move
    if (clip.loop &&
        budgetedLoop &&
        (movementDriven || _phaseTime < _phaseBudget)) {
      _frame = 0;
      return;
    }

    switch (_phase) {
      case _Phase.enterSide:
      case _Phase.enterTop:
        _clampPos();
        unawaited(
            _activate(_Phase.walk, budget: 4 + _rand.nextDouble() * 7));
      case _Phase.walkToSit:
        unawaited(
            _activate(_Phase.sit, budget: 5 + _rand.nextDouble() * 9));
      case _Phase.sit:
        if (_phaseTime < _phaseBudget) {
          _frame = 0;
        } else {
          _decideAfterSit();
        }
      case _Phase.sitToGroom:
        unawaited(
            _activate(_Phase.groom, budget: 4 + _rand.nextDouble() * 5));
      case _Phase.groom:
        if (_phaseTime < _phaseBudget) {
          _frame = 0;
        } else {
          unawaited(_activate(_Phase.groomToSit));
        }
      case _Phase.tailPlay:
        if (_phaseTime < _phaseBudget) {
          _frame = 0;
        } else {
          _tilt = 0;
          _bobDy = 0;
          unawaited(_activate(_Phase.groomToSit));
        }
      case _Phase.jump:
        _jumpDy = 0;
        unawaited(_activate(_Phase.walkToSit));
      case _Phase.groomToSit:
        unawaited(
            _activate(_Phase.sit, budget: 4 + _rand.nextDouble() * 8));
      case _Phase.sitToSleep:
        unawaited(_activate(_Phase.sleep,
            budget: 14 + _rand.nextDouble() * 20));
      case _Phase.sleep:
        if (_phaseTime >= _phaseBudget) {
          unawaited(_activate(_Phase.sleepToSit));
        } else {
          _frame = 0; // keep sleeping, breathing loop
        }
      case _Phase.sleepToSit:
        unawaited(
            _activate(_Phase.sit, budget: 4 + _rand.nextDouble() * 6));
      case _Phase.sleepToAngry:
        unawaited(_activate(_Phase.angry, budget: 2.4));
      case _Phase.angry:
        if (_phaseTime >= _phaseBudget) {
          unawaited(_activate(_Phase.angryToSleep));
        } else {
          _frame = 0;
        }
      case _Phase.angryToSleep:
        unawaited(_activate(_Phase.sleep,
            budget: 12 + _rand.nextDouble() * 18));
      case _Phase.sitToWalk:
        if (_fleeAfterSitToWalk) {
          _fleeAfterSitToWalk = false;
          _startFlee();
        } else {
          unawaited(
              _activate(_Phase.walk, budget: 4 + _rand.nextDouble() * 7));
        }
      case _Phase.leaveSide:
      case _Phase.leaveBottom:
        _goGone();
      case _Phase.peek:
        _frame = 0;
      case _Phase.held:
        _frame = 0;
      case _Phase.gone:
      case _Phase.walk:
      case _Phase.fleeWalk:
      case _Phase.enterBottom:
      case _Phase.leaveTop:
        _frame = 0;
    }
  }

  // -------------------------------------------------------------------------
  // Build: nothing under him, hit-test only his body box.
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final clip = _clip;
    if (clip == null || _phase == _Phase.gone) {
      return const SizedBox.shrink();
    }
    final rotation = _phase == _Phase.peek && _peekEdge == _Edge.top
        ? math.pi
        : _tilt;
    return Stack(
      children: [
        Positioned(
          left: _pos.dx,
          top: _pos.dy + _jumpDy + _bobDy,
          width: _displayW,
          height: _displayH,
          child: RepaintBoundary(
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _CharbonPainter(
                        clip: clip,
                        frame: _frame.clamp(0, clip.frames.length - 1),
                        facingRight: _facingRight,
                        rotation: rotation,
                      ),
                    ),
                  ),
                ),
                // Hit area = his body only (inset from the mostly
                // transparent frame corners); everything outside
                // this box passes touches through untouched.
                Positioned(
                  left: _displayW * 0.14,
                  right: _displayW * 0.1,
                  top: _displayH * 0.08,
                  bottom: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _onTap,
                    // U13: drag him — resisting/upset while held,
                    // escapes off-screen wherever he is put down.
                    onPanStart: (_) {
                      if (_frozen || _loading) return;
                      _jumpDy = 0;
                      _bobDy = 0;
                      _tilt = 0.18;
                      unawaited(_activate(_Phase.held));
                      if (mounted) setState(() {});
                    },
                    onPanUpdate: (d) {
                      if (_phase != _Phase.held) return;
                      // Resistance: he lags against the drag and
                      // leans away, upset.
                      _pos += d.delta * 0.82;
                      _tilt = (-d.delta.dx * 0.02).clamp(-0.35, 0.35);
                      if (d.delta.dx.abs() > 0.5) {
                        _facingRight = d.delta.dx < 0;
                      }
                      _clampPos();
                      if (mounted) setState(() {});
                    },
                    onPanEnd: (_) {
                      if (_phase != _Phase.held) return;
                      _tilt = 0;
                      _startFlee(); // put down -> escape + reappear
                    },
                    onPanCancel: () {
                      if (_phase != _Phase.held) return;
                      _tilt = 0;
                      _startFlee();
                    },
                    child: const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CharbonPainter extends CustomPainter {
  _CharbonPainter({
    required this.clip,
    required this.frame,
    required this.facingRight,
    required this.rotation,
  });
  final _Clip clip;
  final int frame;
  final bool facingRight;
  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    final src = clip.frames[frame];
    final dst = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.save();
    if (rotation != 0) {
      canvas.translate(size.width / 2, size.height * 0.92);
      canvas.rotate(rotation);
      canvas.translate(-size.width / 2, -size.height * 0.92);
    }
    if (!facingRight) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    // Thin ivory edge so the pure-black ink reads on deep-blue
    // screens (the artist's README warning): silhouette stamped
    // in ivory at four 1px offsets under the real drawing. This is
    // an outline, not a disc/circle under him (item 8).
    final edge = Paint()
      ..colorFilter =
          const ColorFilter.mode(Color(0xFFFAF9F5), BlendMode.srcIn)
      ..filterQuality = FilterQuality.medium;
    for (final o in const [
      Offset(1.1, 0),
      Offset(-1.1, 0),
      Offset(0, 1.1),
      Offset(0, -1.1),
    ]) {
      canvas.drawImageRect(clip.image, src, dst.shift(o), edge);
    }
    canvas.drawImageRect(
      clip.image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CharbonPainter old) =>
      old.frame != frame ||
      old.clip != clip ||
      old.facingRight != facingRight ||
      old.rotation != rotation;
}
