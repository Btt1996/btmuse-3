import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'cat_painter.dart';
import 'cat_vector.dart';
import 'sharbon_engine.dart';
import '../perf/scroll_activity.dart';

/// Live Charbon settings from an enabled import-settings `charbon`
/// mod. ModRuntime writes this on apply; disabling the mod writes
/// [SharbonModSettings.defaults] back. The shell listens and rebuilds
/// the overlay (size) + engine (frequency/weights/animations).
final ValueNotifier<SharbonModSettings> sharbonModSettings =
    ValueNotifier<SharbonModSettings>(SharbonModSettings.defaults);

/// Sharbon overlay — BT Dive Charbon, ported 2026-12-18 on Ahmed's
/// order "Use same animations as bt dive".
///
/// Rendering is Dive's parametric vector cat (cat_vector.dart, port of
/// CatVector.cs) drawn by cat_painter.dart (port of CatDraw.DrawCat,
/// minus the glass bubble — bubble is Dive only, Charbon is free in
/// Btmus). Mode changes morph the whole pose vector, cubic ease,
/// 350ms, from the on-screen snapshot: no teleport, no deformation.
/// The invented sprite choreography (bob, squash-stretch, skew, zzz,
/// roll/hop transforms) is removed; only legs, tail, eyelid and
/// whole translation move, per the Motion Bible.
///
/// Engine states map to Dive modes in [_diveMode]: sleep, idle
/// rotation (rest/sit/groom/looking/happy/stretch), thinking x3,
/// working x3, connect sniff, watching, leaving, returning, waking,
/// waiting, paused. Position still glides on a spring (whole
/// translation) so he never freezes between progress updates.
///
/// Battery/accessibility: ticker pauses when hidden, absent, disabled
/// or reduce-motion (frozen first pose). Never blocks UI except the
/// 56dp hit disc on Sharbon himself.
class SharbonOverlay extends StatefulWidget {
  final SharbonEngine engine;
  final bool playing;
  final bool folded;
  final double progress;
  final bool busy;
  final bool connecting;
  final bool hasTrack;
  final bool visible;
  final double size;
  final SharbonPoint homePoint;
  final SharbonPoint dropletPoint;
  final double progressY;
  final bool? reduceMotion;

  /// Increment to make Sharbon happy-hop (e.g. download complete).
  final int celebrateTick;

  const SharbonOverlay({
    super.key,
    required this.engine,
    required this.playing,
    required this.folded,
    this.progress = 0,
    this.busy = false,
    this.connecting = false,
    this.hasTrack = true,
    this.visible = true,
    this.size = 104,
    this.homePoint = SharbonPoint.home,
    this.dropletPoint = const SharbonPoint(0.84, 0.82),
    this.progressY = 0.90,
    this.reduceMotion,
    this.celebrateTick = 0,
  });

  @override
  State<SharbonOverlay> createState() => _SharbonOverlayState();
}

class _SharbonOverlayState extends State<SharbonOverlay>
    with SingleTickerProviderStateMixin {
  StreamSubscription<SharbonSnapshot>? _subscription;
  late final Ticker _ticker;
  bool _reduceMotion = false;

  // Continuous motion state (normalised screen coordinates).
  Offset _pos = const Offset(0.82, 0.78);
  Offset _vel = Offset.zero;
  Offset _target = const Offset(0.82, 0.78);
  Size _screen = const Size(400, 800);
  double _t = 0; // elapsed seconds while ticker runs
  double _stateStart = 0;
  double _flip = -1; // animated facing, -1 left … 1 right
  int _lastSequence = -1;
  int _frame = 0;
  Duration? _lastTick;

  // BT Dive vector animator (350ms cubic pose morph).
  final CatAnimator _cat = CatAnimator();
  SharbonState? _prevState;
  double _wakeUntil = -1;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    final s = widget.engine.snapshot;
    _pos = _targetOf(s);
    _target = _pos;
    _flip = s.facingLeft ? -1 : 1;
    _subscribe();
    _syncInputs();
    _syncTicker();
    bttScrollActive.addListener(_onScrollChanged);
  }

  // 4.2 performance: pause Charbon's ticker while a list is scrolling so
  // the scroll keeps every frame; he resumes at the same pose after.
  void _onScrollChanged() {
    if (!mounted) return;
    _syncTicker();
    setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        widget.reduceMotion ?? MediaQuery.disableAnimationsOf(context);
    widget.engine.setReduceMotion(_reduceMotion);
    _syncTicker();
  }

  @override
  void didUpdateWidget(SharbonOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      unawaited(_subscription?.cancel());
      _lastSequence = -1;
      _pos = _targetOf(widget.engine.snapshot);
      _target = _pos;
      _subscribe();
    }
    if (widget.celebrateTick != oldWidget.celebrateTick) {
      widget.engine.celebrate();
    }
    _reduceMotion =
        widget.reduceMotion ?? MediaQuery.disableAnimationsOf(context);
    _syncInputs();
    _syncTicker();
  }

  @override
  void dispose() {
    bttScrollActive.removeListener(_onScrollChanged);
    unawaited(_subscription?.cancel());
    _ticker.dispose();
    super.dispose();
  }

  void _subscribe() {
    _subscription = widget.engine.snapshots.listen((s) {
      if (!mounted) return;
      if (s.sequence != _lastSequence) {
        _lastSequence = s.sequence;
        _stateStart = _t;
        if (s.fromPoint != null) {
          // Teleport to the entry point, then glide in.
          _pos = Offset(s.fromPoint!.x, s.fromPoint!.y);
          _vel = Offset.zero;
        }
        if (_prevState == SharbonState.sleeping &&
            s.state != SharbonState.sleeping &&
            s.state != SharbonState.madEscape) {
          _wakeUntil = _t + 1.4; // Dive waking morph out of the loaf
        }
        _prevState = s.state;
      }
      _syncTicker();
      setState(() {});
    });
  }

  void _syncInputs() {
    final engine = widget.engine;
    engine.setPlayback(playing: widget.playing, hasTrack: widget.hasTrack);
    engine.setFolded(widget.folded);
    engine.setBusy(widget.busy);
    engine.setConnecting(widget.connecting);
    engine.setReduceMotion(_reduceMotion);
    engine.setPlayGates(modalOpen: !widget.visible);
  }

  bool get _tickerWanted {
    final s = widget.engine.snapshot;
    return widget.visible &&
        s.enabled &&
        s.visible &&
        !_reduceMotion &&
        !bttScrollActive.value;
  }

  void _syncTicker() {
    if (_tickerWanted && !_ticker.isActive) {
      _lastTick = null;
      unawaited(_ticker.start());
    } else if (!_tickerWanted && _ticker.isActive) {
      _ticker.stop();
      // Settle instantly on the target when motion is off/hidden.
      _pos = _targetOf(widget.engine.snapshot);
      _vel = Offset.zero;
      _cat.freeze(_diveMode(widget.engine.snapshot));
    }
  }

  Offset _targetOf(SharbonSnapshot s) {
    final p = switch (s.state) {
      SharbonState.walkProgress =>
        SharbonPoint(widget.progress.clamp(0.0, 1.0), widget.progressY),
      SharbonState.catchDroplet => SharbonPoint(
          (widget.dropletPoint.x - 0.11).clamp(0.0, 1.0),
          widget.dropletPoint.y + 0.01,
        ),
      SharbonState.sleeping ||
      SharbonState.resting ||
      SharbonState.thinking ||
      SharbonState.sniffing ||
      SharbonState.stretchYawn ||
      SharbonState.scratch ||
      SharbonState.pounce ||
      SharbonState.roll ||
      SharbonState.sitTail ||
      SharbonState.lookAround ||
      SharbonState.shake ||
      SharbonState.happyHop =>
        s.spot == SharbonSpot.home ? widget.homePoint : s.point,
      _ => s.point,
    };
    return Offset(p.x, p.y);
  }

  /// Spring stiffness per state: escapes/runs are snappy, walking the
  /// progress stream is a gentle continuous follow.
  double get _stiffness {
    final s = widget.engine.snapshot;
    return switch ((s.state, s.phase)) {
      (SharbonState.madEscape, SharbonPhase.escaping) ||
      (SharbonState.fingerRun, SharbonPhase.running) ||
      (SharbonState.jumpVoid, _) =>
        90.0,
      (SharbonState.walkProgress, _) => 7.0,
      (SharbonState.reenter, _) => 22.0,
      (SharbonState.hangTop, _) || (SharbonState.peekBottom, _) => 30.0,
      _ => 26.0,
    };
  }

  void _onTick(Duration elapsed) {
    final last = _lastTick;
    _lastTick = elapsed;
    if (last == null) return;
    var dt = (elapsed - last).inMicroseconds / 1e6;
    if (dt <= 0) return;
    dt = math.min(dt, 0.05); // clamp hitches; never jump
    _t += dt;
    _frame++;

    final s = widget.engine.snapshot;
    _target = _targetOf(s);

    // Critically-damped-ish spring: continuous glide, eased arrival.
    final k = _stiffness;
    final damping = 2 * math.sqrt(k) * 0.92;
    final accel = (_target - _pos) * k - _vel * damping;
    _vel += accel * dt;
    _pos += _vel * dt;

    // Dive pose: continuous function of time, morph on mode change.
    _cat.setMode(_diveMode(s));
    _cat.advance(dt);

    // Smooth facing flip through zero (a turn, never a snap).
    final flipTarget = s.facingLeft ? -1.0 : 1.0;
    _flip += (flipTarget - _flip) * math.min(1, dt * 7);

    // Sleep/rest breathing does not need 60fps paints: ~20fps.
    final idle =
        s.state == SharbonState.sleeping || s.state == SharbonState.resting;
    if (idle && _frame % 3 != 0) return;
    if (mounted) setState(() {});
  }

  /// Engine state -> BT Dive mode. Rotations use Dive's own holds
  /// (CatPoseMachine): thinking x3 while busy (scan/search), idle x6
  /// while resting awake. Working x3 split by Btmus job: working =
  /// walking the progress stream, working2 = paws pressing (droplet
  /// catch), working3 = lean/reach (pounce).
  String _diveMode(SharbonSnapshot s) {
    if (_t < _wakeUntil &&
        (s.state == SharbonState.resting ||
            s.state == SharbonState.walkProgress ||
            s.state == SharbonState.thinking)) {
      return 'waking';
    }
    final stateT = math.max(0.0, _t - _stateStart);
    String rotating(List<(String, double)> rotation) {
      final cycle = rotation.fold(0.0, (a, r) => a + r.$2);
      var phase = cycle > 0 ? stateT % cycle : 0.0;
      for (final (mode, hold) in rotation) {
        if (phase < hold) return mode;
        phase -= hold;
      }
      return rotation.last.$1;
    }

    return switch (s.state) {
      // No song: sleep loaf. Track paused long: Dive paused, frozen.
      SharbonState.sleeping =>
        widget.hasTrack && !widget.playing ? 'paused' : 'sleep',
      SharbonState.madEscape => s.phase == SharbonPhase.madStare
          ? 'watching' // slit-eye stare at the finger
          : 'leaving',
      SharbonState.reenter => 'working', // walks back in
      SharbonState.fingerRun => s.phase == SharbonPhase.lookBack
          ? 'returning' // turns back to face the finger
          : 'leaving',
      SharbonState.hangTop => 'looking', // whole body inverted in build
      SharbonState.peekBottom => 'sit',
      SharbonState.jumpVoid => 'leaving',
      SharbonState.walkProgress => 'working',
      SharbonState.catchDroplet => 'working2',
      SharbonState.thinking => rotating(const [
          ('thinking', 2.4),
          ('thinking2', 2.6),
          ('thinking3', 2.8),
        ]),
      SharbonState.sniffing => 'connect',
      // Paused with a track: Dive waiting, front-sit signature pose.
      // Otherwise Dive idle rotation while awake.
      SharbonState.resting => widget.hasTrack && !widget.playing
          ? 'waiting'
          : rotating(const [
              ('rest', 3.0),
              ('sit', 2.8),
              ('groom', 2.5),
              ('looking', 3.5),
              ('happy', 2.5),
              ('stretch', 2.8),
            ]),
      SharbonState.stretchYawn => 'stretch',
      SharbonState.scratch => 'groom',
      SharbonState.pounce => 'working3',
      SharbonState.roll => 'happy',
      SharbonState.sitTail => 'sit',
      SharbonState.lookAround => 'looking',
      SharbonState.shake => 'groom',
      SharbonState.happyHop => 'happy',
    };
  }

  void _onTouch(Offset localInDisc, Size screen) {
    final finger = SharbonPoint(
      _pos.dx + (localInDisc.dx - 28) / screen.width,
      _pos.dy + (localInDisc.dy - 28) / screen.height,
    );
    widget.engine.touch(finger: finger);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.engine.snapshot;
    if (!widget.visible || !snapshot.enabled) {
      return const SizedBox.shrink();
    }
    if (_reduceMotion) {
      _pos = _targetOf(snapshot);
      _flip = snapshot.facingLeft ? -1 : 1;
    }
    final catW = widget.size;
    final catH = widget.size * 0.92;

    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _screen = Size(constraints.maxWidth, constraints.maxHeight);
          var centre =
              Offset(_pos.dx * _screen.width, _pos.dy * _screen.height);
          if (snapshot.state == SharbonState.hangTop &&
              snapshot.phase != SharbonPhase.exitingPlay) {
            centre = centre.translate(0, -catH * 0.08);
          } else if (snapshot.state == SharbonState.peekBottom &&
              snapshot.phase != SharbonPhase.exitingPlay) {
            centre = centre.translate(0, catH * 0.18);
          }
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: centre.dx - catW / 2,
                top: centre.dy - catH / 2,
                width: catW,
                height: catH,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    IgnorePointer(child: _buildCat(snapshot, catW, catH)),
                    if (snapshot.visible)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => _onTouch(d.localPosition, _screen),
                        onPanStart: (d) => _onTouch(d.localPosition, _screen),
                        child: const SizedBox(width: 56, height: 56),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCat(SharbonSnapshot s, double catW, double catH) {
    if (_reduceMotion) _cat.freeze(_diveMode(s));
    // Whole-body placement only: hanging inverts him from the top
    // edge, peeking rises from the bottom. No bob/squash/skew.
    final rotation = s.state == SharbonState.hangTop ? math.pi : 0.0;
    return AnimatedOpacity(
      opacity: s.visible ? 1 : 0,
      duration: _reduceMotion
          ? const Duration(milliseconds: 1)
          : const Duration(milliseconds: 200),
      // Item 45: isolate Charbon's repaints from the sea/UI layers.
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(catW, catH),
          painter: CatPainter(_cat.current, flip: _flip, rotation: rotation),
        ),
      ),
    );
  }
}
