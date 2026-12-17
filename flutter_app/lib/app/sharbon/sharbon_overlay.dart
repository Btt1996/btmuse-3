import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'sharbon_engine.dart';

/// Sharbon overlay — Btmus 4.0 Phase 1 (architecture §3).
///
/// Renders the exact cat v2 sprites from `assets/sharbon/` according to
/// [SharbonEngine] snapshots. Transform/opacity animation only; sprite
/// swaps for the 12-frame walk (10fps). The overlay never blocks the UI:
/// everything is [IgnorePointer] except a 56dp hit disc on Sharbon
/// himself, and he is excluded from semantics (decorative).
///
/// Integrator wiring (shell):
/// ```dart
/// Stack(fit: StackFit.expand, children: [
///   page,
///   SharbonOverlay(
///     engine: sharbonEngine,      // owned + disposed by the integrator
///     playing: isPlaying,
///     folded: barFolded,
///     progress: playheadFraction, // 0…1
///     busy: scanOrProviderBusy,
///     connecting: connectBusy,
///     visible: !keyboardOpen && !dialogOpen && !videoFullscreen,
///   ),
///   topLockup,
///   foldingBar,
/// ])
/// ```
/// plus `assets/sharbon/` in pubspec `flutter.assets`. Props are
/// forwarded to the engine on every rebuild; engine setters are
/// idempotent, so this is cheap. Reduce-motion follows
/// `MediaQuery.disableAnimations` unless [reduceMotion] overrides it:
/// static sprite, no breathing/walk cycle, no random play (engine-side).
class SharbonOverlay extends StatefulWidget {
  final SharbonEngine engine;
  final bool playing;
  final bool folded;

  /// Playhead fraction 0…1; Sharbon walks at this x in walkProgress.
  final double progress;
  final bool busy;
  final bool connecting;
  final bool hasTrack;

  /// False hides Sharbon and closes the random-play modal gate
  /// (keyboard, dialogs, video fullscreen).
  final bool visible;

  /// Cat width in dp. Height follows the sprite box (0.92 × width).
  final double size;

  /// Where sleeping/resting/thinking/sniffing sit (normalised centre).
  final SharbonPoint homePoint;

  /// Centre of the folded droplet; he reaches for it from beside it.
  final SharbonPoint dropletPoint;

  /// Normalised y of the progress stream he walks.
  final double progressY;

  /// Override for reduce-motion; null follows the platform setting.
  final bool? reduceMotion;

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
  });

  @override
  State<SharbonOverlay> createState() => _SharbonOverlayState();
}

/// Sprite asset paths (exact cat v2, copied from design v2 assets).
abstract final class SharbonSprites {
  static const String sleep = 'assets/sharbon/cat-sleep.png';
  static const String rest = 'assets/sharbon/cat-rest.png';
  static const String stand = 'assets/sharbon/cat-stand.png';
  static const String think = 'assets/sharbon/cat-think.png';
  static const String connect = 'assets/sharbon/cat-connect.png';
  static const String mad = 'assets/sharbon/cat-mad.png';
  static const List<String> walk = [
    'assets/sharbon/cat-walk-1.png',
    'assets/sharbon/cat-walk-2.png',
    'assets/sharbon/cat-walk-3.png',
    'assets/sharbon/cat-walk-4.png',
    'assets/sharbon/cat-walk-5.png',
    'assets/sharbon/cat-walk-6.png',
    'assets/sharbon/cat-walk-7.png',
    'assets/sharbon/cat-walk-8.png',
    'assets/sharbon/cat-walk-9.png',
    'assets/sharbon/cat-walk-10.png',
    'assets/sharbon/cat-walk-11.png',
    'assets/sharbon/cat-walk-12.png',
  ];
}

class _SharbonOverlayState extends State<SharbonOverlay>
    with SingleTickerProviderStateMixin {
  StreamSubscription<SharbonSnapshot>? _subscription;
  late final AnimationController _loop;
  Timer? _walkTimer;
  int _walkFrame = 0;
  bool _reduceMotion = false;

  // Position tween bookkeeping: each engine sequence animates from
  // _tweenBegin (teleport point or previous target) to the new target.
  int _lastSequence = -1;
  SharbonPoint _tweenBegin = SharbonPoint.home;
  SharbonPoint _lastTarget = SharbonPoint.home;

  @override
  void initState() {
    super.initState();
    _loop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _lastTarget = _targetPoint(widget.engine.snapshot);
    _tweenBegin = _lastTarget;
    _subscribe();
    _syncInputs();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        widget.reduceMotion ?? MediaQuery.disableAnimationsOf(context);
    widget.engine.setReduceMotion(_reduceMotion);
    _syncMotion();
  }

  @override
  void didUpdateWidget(SharbonOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.engine != widget.engine) {
      unawaited(_subscription?.cancel());
      _lastSequence = -1;
      _lastTarget = _targetPoint(widget.engine.snapshot);
      _tweenBegin = _lastTarget;
      _subscribe();
    }
    _reduceMotion =
        widget.reduceMotion ?? MediaQuery.disableAnimationsOf(context);
    _syncInputs();
    _syncMotion();
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    _walkTimer?.cancel();
    _loop.dispose();
    super.dispose();
  }

  void _subscribe() {
    _subscription = widget.engine.snapshots.listen((_) {
      if (!mounted) return;
      _syncMotion();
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

  bool get _isWalking {
    final s = widget.engine.snapshot;
    return switch ((s.state, s.phase)) {
      (SharbonState.walkProgress, _) ||
      (SharbonState.reenter, _) ||
      (SharbonState.fingerRun, SharbonPhase.running) ||
      (SharbonState.madEscape, SharbonPhase.escaping) ||
      (SharbonState.jumpVoid, SharbonPhase.exitingPlay) =>
        true,
      _ => false,
    };
  }

  bool get _isLooping {
    final s = widget.engine.snapshot;
    return switch (s.state) {
      SharbonState.sleeping ||
      SharbonState.catchDroplet ||
      SharbonState.thinking ||
      SharbonState.sniffing ||
      SharbonState.hangTop ||
      SharbonState.peekBottom =>
        true,
      _ => false,
    };
  }

  void _syncMotion() {
    if (_isWalking && !_reduceMotion && widget.visible) {
      _walkTimer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (mounted) setState(() => _walkFrame = (_walkFrame + 1) % 12);
      });
    } else {
      _walkTimer?.cancel();
      _walkTimer = null;
    }
    if (_isLooping && !_reduceMotion && widget.visible) {
      if (!_loop.isAnimating) unawaited(_loop.repeat(reverse: true));
    } else if (_loop.isAnimating) {
      _loop.stop();
    }
  }

  /// Normalised centre anchor for a snapshot, applying overlay props.
  SharbonPoint _targetPoint(SharbonSnapshot s) {
    return switch (s.state) {
      SharbonState.walkProgress =>
        SharbonPoint(widget.progress.clamp(0.0, 1.0), widget.progressY),
      SharbonState.catchDroplet => SharbonPoint(
          (widget.dropletPoint.x - 0.11).clamp(0.0, 1.0),
          widget.dropletPoint.y + 0.01,
        ),
      SharbonState.sleeping ||
      SharbonState.resting ||
      SharbonState.thinking ||
      SharbonState.sniffing =>
        s.spot == SharbonSpot.home ? widget.homePoint : s.point,
      _ => s.point,
    };
  }

  String _spriteFor(SharbonSnapshot s) {
    final walkFrame = SharbonSprites.walk[_reduceMotion ? 0 : _walkFrame];
    return switch ((s.state, s.phase)) {
      (SharbonState.sleeping, _) => SharbonSprites.sleep,
      (SharbonState.madEscape, SharbonPhase.madStare) => SharbonSprites.mad,
      (SharbonState.madEscape, _) => walkFrame,
      (SharbonState.reenter, _) => walkFrame,
      (SharbonState.fingerRun, SharbonPhase.running) => walkFrame,
      (SharbonState.fingerRun, _) => SharbonSprites.stand,
      (SharbonState.hangTop, _) => SharbonSprites.stand,
      (SharbonState.peekBottom, _) => SharbonSprites.stand,
      (SharbonState.jumpVoid, _) => walkFrame,
      (SharbonState.walkProgress, _) =>
        _reduceMotion ? SharbonSprites.stand : walkFrame,
      (SharbonState.catchDroplet, _) => SharbonSprites.stand,
      (SharbonState.thinking, _) => SharbonSprites.think,
      (SharbonState.sniffing, _) => SharbonSprites.connect,
      (SharbonState.resting, _) => SharbonSprites.rest,
    };
  }

  Duration _tweenDuration(SharbonSnapshot s) {
    if (_reduceMotion) return const Duration(milliseconds: 1);
    final config = widget.engine.config;
    return switch ((s.state, s.phase)) {
      (SharbonState.walkProgress, _) => const Duration(milliseconds: 300),
      (SharbonState.madEscape, SharbonPhase.escaping) => config.escapeRun,
      (SharbonState.reenter, _) => config.reenterWalk,
      (SharbonState.fingerRun, SharbonPhase.running) => config.fingerRunTime,
      (SharbonState.hangTop, SharbonPhase.enteringPlay) ||
      (SharbonState.peekBottom, SharbonPhase.enteringPlay) ||
      (SharbonState.hangTop, SharbonPhase.exitingPlay) ||
      (SharbonState.peekBottom, SharbonPhase.exitingPlay) =>
        config.playEnterExit,
      (SharbonState.jumpVoid, SharbonPhase.exitingPlay) => config.jumpExit,
      _ => const Duration(milliseconds: 450),
    };
  }

  void _onTouch(Offset localInDisc, Size screen) {
    final s = widget.engine.snapshot;
    final centre = _targetPoint(s);
    // Disc is 56dp centred on the cat; convert the touch offset to a
    // normalised finger point so the engine knows which way to run.
    final finger = SharbonPoint(
      centre.x + (localInDisc.dx - 28) / screen.width,
      centre.y + (localInDisc.dy - 28) / screen.height,
    );
    widget.engine.touch(finger: finger);
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = widget.engine.snapshot;
    if (!widget.visible || !snapshot.enabled) {
      return const SizedBox.shrink();
    }

    final target = _targetPoint(snapshot);
    if (snapshot.sequence != _lastSequence) {
      _tweenBegin = snapshot.fromPoint ?? _lastTarget;
      _lastSequence = snapshot.sequence;
    }
    _lastTarget = target;

    final catW = widget.size;
    final catH = widget.size * 0.92;

    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final screen = Size(constraints.maxWidth, constraints.maxHeight);
          Offset centreOf(SharbonPoint p) {
            var centre = Offset(p.x * screen.width, p.y * screen.height);
            // Edge poses: hang upside-down from the top edge, peek with
            // only the head/shoulders above the bottom edge.
            if (snapshot.state == SharbonState.hangTop &&
                snapshot.phase != SharbonPhase.exitingPlay) {
              centre = centre.translate(0, -catH * 0.08);
            } else if (snapshot.state == SharbonState.peekBottom &&
                snapshot.phase != SharbonPhase.exitingPlay) {
              centre = centre.translate(0, catH * 0.18);
            }
            return centre;
          }

          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              TweenAnimationBuilder<Offset>(
                key: ValueKey<int>(snapshot.sequence),
                tween: Tween<Offset>(
                  begin: centreOf(_tweenBegin),
                  end: centreOf(target),
                ),
                duration: _tweenDuration(snapshot),
                curve: snapshot.state == SharbonState.walkProgress
                    ? Curves.linear
                    : Curves.easeOutCubic,
                builder: (context, centre, _) {
                  return Positioned(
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
                            onTapDown: (d) => _onTouch(d.localPosition, screen),
                            onPanStart: (d) =>
                                _onTouch(d.localPosition, screen),
                            child: const SizedBox(width: 56, height: 56),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCat(SharbonSnapshot snapshot, double catW, double catH) {
    return AnimatedOpacity(
      opacity: snapshot.visible ? 1 : 0,
      duration: _reduceMotion
          ? const Duration(milliseconds: 1)
          : const Duration(milliseconds: 200),
      child: AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          // Loop phase 0…1…0; sine gives a soft in/out.
          final t = _reduceMotion ? 0.0 : math.sin(_loop.value * math.pi);
          var scale = 1.0;
          var rotation = 0.0;
          var dy = 0.0;
          var dx = 0.0;
          switch (snapshot.state) {
            case SharbonState.sleeping:
              scale = 1.0 + 0.02 * t; // slow breathing 1.00–1.02
            case SharbonState.catchDroplet:
              // Paw-reach loop toward the droplet (to his right).
              rotation = -0.07 * t;
              dx = 5 * t;
              dy = -4 * t;
            case SharbonState.thinking:
              rotation = 0.03 * t;
            case SharbonState.sniffing:
              dx = 3 * t;
              dy = 2 * t;
            case SharbonState.hangTop:
              rotation = math.pi + 0.05 * (t - 0.5); // upside-down sway
            case SharbonState.peekBottom:
              dy = -3 * t;
            default:
              break;
          }
          final flip = snapshot.facingLeft ? -1.0 : 1.0;
          return Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.rotate(
              angle: rotation,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(flip * scale, scale, 1),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    // Charbon is free in Btmus: no bubble, no circle,
                    // no disc behind him (unlike BT Dive). He roams
                    // the screen as himself over the btbg55 sea.
                    Image.asset(
                      _spriteFor(snapshot),
                      width: catW,
                      height: catH,
                      fit: BoxFit.contain,
                      cacheWidth: (catW * 3).round(),
                      alignment: Alignment.bottomCenter,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium,
                      // Before the integrator adds assets/sharbon/ to
                      // pubspec (and in tests) render nothing instead
                      // of an error box.
                      errorBuilder: (context, error, stack) =>
                          SizedBox(width: catW, height: catH),
                    ),
                    if (snapshot.state == SharbonState.sleeping)
                      Positioned(
                        top: -6 - 4 * t,
                        right: catW * 0.08,
                        child: Opacity(
                          opacity: _reduceMotion ? 0.85 : 0.45 + 0.4 * t,
                          child: const Text(
                            'z z z',
                            style: TextStyle(
                              color: Color(0xD9FAF9F5),
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
