import 'dart:async';
import 'dart:math';

/// Sharbon engine — Btmus 4.0 Phase 1 (architecture §3).
///
/// Pure Dart state machine: no Flutter imports, so every transition is
/// unit-testable with an injected [Random] and an injected timer factory.
/// The overlay widget (`sharbon_overlay.dart`) only renders [snapshot]s;
/// all behaviour decisions live here.
///
/// Inputs (all setters are idempotent — repeating the same value is a
/// no-op and never resets a timer, so a rebuilding widget may forward
/// its props on every frame):
///  * [setPlayback]   — playing / paused / no track.
///  * [setFolded]     — folding bar folded to the droplet.
///  * [setBusy]       — scan / provider / mod work in progress.
///  * [setConnecting] — connect / import connecting.
///  * [touch]         — the user tapped/dragged on Sharbon himself.
///  * [setPlayGates]  — foreground / modal / typing / fast-scroll gates
///                      for random play.
///  * [setReduceMotion], [setEnabled] — accessibility + Settings ON/OFF.
///
/// Base state (when no transient sequence is running), highest first:
/// catchDroplet (folded) > thinking (busy) > sniffing (connecting) >
/// walkProgress (playing) > resting (awake hold / recently paused) >
/// sleeping (nothing playing, or paused long).
///
/// Transient sequences: madEscape → reenter, fingerRun, and the random
/// plays hangTop / peekBottom / jumpVoid (jumpVoid also ends in reenter).
/// Folded/busy/connecting/playing inputs interrupt a random play,
/// fingerRun or reenter immediately, but never madEscape: he is gone,
/// and the new base state applies when he walks back in.

enum SharbonState {
  sleeping,
  madEscape,
  reenter,
  fingerRun,
  hangTop,
  peekBottom,
  jumpVoid,
  walkProgress,
  catchDroplet,
  thinking,
  sniffing,
  resting,
  // In-place animations (2026-12-18): same silhouette, transform-driven
  // in the overlay. stretchYawn also fires on wake from sleep.
  stretchYawn,
  scratch,
  pounce,
  roll,
  sitTail,
  lookAround,
  shake,
  happyHop,
}

/// Sub-phase inside a state. [steady] for the base states.
enum SharbonPhase {
  steady,
  madStare, // madEscape: 600ms slit-eye stare at the user
  escaping, // madEscape: running off the nearest edge
  absent, // madEscape / jumpVoid: off-screen, invisible
  entering, // reenter: walking in from an edge
  running, // fingerRun: running away from the finger
  lookBack, // fingerRun: stopped, looking back at the finger
  enteringPlay, // hangTop / peekBottom: coming into view
  holdingPlay, // hangTop / peekBottom: hanging / peeking
  exitingPlay, // hangTop / peekBottom / jumpVoid: leaving
}

/// Named places Sharbon can be. The overlay maps these (via
/// [SharbonSnapshot.point]) to pixels.
enum SharbonSpot { home, left, right, top, bottom, droplet, progress }

/// Normalised screen point, (0,0) top-left … (1,1) bottom-right.
/// Values outside 0…1 mean off-screen (escape / entry points).
class SharbonPoint {
  final double x;
  final double y;
  const SharbonPoint(this.x, this.y);

  static const SharbonPoint home = SharbonPoint(0.82, 0.78);
  static const SharbonPoint left = SharbonPoint(0.12, 0.78);
  static const SharbonPoint right = SharbonPoint(0.88, 0.78);

  @override
  bool operator ==(Object other) =>
      other is SharbonPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'SharbonPoint($x, $y)';
}

/// Immutable view of the engine at one moment. [sequence] increments on
/// every emitted change so renderers can key animations to transitions.
class SharbonSnapshot {
  final SharbonState state;
  final SharbonPhase phase;
  final SharbonSpot spot;

  /// Where Sharbon is heading / sitting (normalised centre anchor).
  final SharbonPoint point;

  /// Off-screen start point for this phase, when he must teleport there
  /// first and then animate to [point] (reenter, hang, peek). Null when
  /// he simply animates from wherever he already is.
  final SharbonPoint? fromPoint;

  final bool facingLeft;
  final bool visible;
  final bool enabled;
  final int sequence;

  const SharbonSnapshot({
    required this.state,
    required this.phase,
    required this.spot,
    required this.point,
    required this.fromPoint,
    required this.facingLeft,
    required this.visible,
    required this.enabled,
    required this.sequence,
  });

  bool get isAwake => state != SharbonState.sleeping;
  bool get isTransient => switch (state) {
        SharbonState.madEscape ||
        SharbonState.reenter ||
        SharbonState.fingerRun ||
        SharbonState.hangTop ||
        SharbonState.peekBottom ||
        SharbonState.jumpVoid ||
        SharbonState.stretchYawn ||
        SharbonState.scratch ||
        SharbonState.pounce ||
        SharbonState.roll ||
        SharbonState.sitTail ||
        SharbonState.lookAround ||
        SharbonState.shake ||
        SharbonState.happyHop =>
          true,
        _ => false,
      };

  @override
  bool operator ==(Object other) =>
      other is SharbonSnapshot &&
      other.state == state &&
      other.phase == phase &&
      other.spot == spot &&
      other.point == point &&
      other.fromPoint == fromPoint &&
      other.facingLeft == facingLeft &&
      other.visible == visible &&
      other.enabled == enabled &&
      other.sequence == sequence;

  @override
  int get hashCode => Object.hash(state, phase, spot, point, fromPoint,
      facingLeft, visible, enabled, sequence);

  @override
  String toString() =>
      'SharbonSnapshot($state/$phase @$spot $point visible=$visible #$sequence)';
}

/// Handle for a scheduled callback, so tests can substitute a fake clock.
abstract class SharbonTimerHandle {
  void cancel();
  bool get isActive;
}

typedef SharbonTimerFactory = SharbonTimerHandle Function(
    Duration delay, void Function() callback);

class _RealTimer implements SharbonTimerHandle {
  final Timer _timer;
  _RealTimer(Duration delay, void Function() callback)
      : _timer = Timer(delay, callback);
  @override
  void cancel() => _timer.cancel();
  @override
  bool get isActive => _timer.isActive;
}

SharbonTimerHandle _realTimerFactory(Duration delay, void Function() cb) =>
    _RealTimer(delay, cb);

/// Tunable timings/weights. Defaults are the architecture §3 values;
/// durations the architecture leaves open (paused-long, awake hold,
/// run speeds) are chosen here and named so they are easy to retune.
class SharbonConfig {
  final Duration madStare; // 600ms, architecture-fixed
  final Duration escapeRun;
  final Duration madAbsentMin; // 2s, architecture-fixed range 2–4s
  final Duration madAbsentMax;
  final Duration reenterWalk;
  final Duration fingerRunTime;
  final Duration fingerLookBack;
  final Duration playMin; // hang/peek hold total 2–3s
  final Duration playMax;
  final Duration playEnterExit; // each end of hang/peek
  final Duration jumpExit;
  final Duration jumpAbsentMin; // 1–3s, architecture-fixed
  final Duration jumpAbsentMax;
  final Duration randomPlayMin; // 45–120s, architecture-fixed
  final Duration randomPlayMax;
  final Duration randomPlayGateRetry;
  final Duration pausedSleepDelay; // "paused long" → sleeping
  final Duration awakeHold; // awake resting before sleep, after events
  final int hangWeight;
  final int peekWeight;
  final int jumpWeight;
  final int stretchWeight;
  final int scratchWeight;
  final int pounceWeight;
  final int rollWeight;
  final int sitTailWeight;
  final int lookAroundWeight;
  final int shakeWeight;

  const SharbonConfig({
    this.madStare = const Duration(milliseconds: 600),
    this.escapeRun = const Duration(milliseconds: 500),
    this.madAbsentMin = const Duration(seconds: 2),
    this.madAbsentMax = const Duration(seconds: 4),
    this.reenterWalk = const Duration(milliseconds: 900),
    this.fingerRunTime = const Duration(milliseconds: 650),
    this.fingerLookBack = const Duration(milliseconds: 700),
    this.playMin = const Duration(seconds: 2),
    this.playMax = const Duration(seconds: 3),
    this.playEnterExit = const Duration(milliseconds: 350),
    this.jumpExit = const Duration(milliseconds: 450),
    this.jumpAbsentMin = const Duration(seconds: 1),
    this.jumpAbsentMax = const Duration(seconds: 3),
    this.randomPlayMin = const Duration(seconds: 45),
    this.randomPlayMax = const Duration(seconds: 120),
    this.randomPlayGateRetry = const Duration(seconds: 15),
    this.pausedSleepDelay = const Duration(seconds: 180),
    this.awakeHold = const Duration(seconds: 180),
    this.hangWeight = 3,
    this.peekWeight = 3,
    this.jumpWeight = 2,
    this.stretchWeight = 2,
    this.scratchWeight = 2,
    this.pounceWeight = 2,
    this.rollWeight = 1,
    this.sitTailWeight = 2,
    this.lookAroundWeight = 2,
    this.shakeWeight = 1,
  });

  /// How long an in-place animation state runs before returning to base.
  Duration animationDuration(SharbonState state) => switch (state) {
        SharbonState.stretchYawn => const Duration(milliseconds: 2200),
        SharbonState.scratch => const Duration(milliseconds: 1800),
        SharbonState.pounce => const Duration(milliseconds: 1400),
        SharbonState.roll => const Duration(milliseconds: 1600),
        SharbonState.sitTail => const Duration(milliseconds: 3200),
        SharbonState.lookAround => const Duration(milliseconds: 2600),
        SharbonState.shake => const Duration(milliseconds: 1100),
        SharbonState.happyHop => const Duration(milliseconds: 1300),
        _ => Duration.zero,
      };
}

/// Declarative Charbon settings from an import-settings `charbon` mod
/// module. Defaults = built-in behaviour; disabling the mod reapplies
/// [SharbonModSettings.defaults], so nothing sticks.
class SharbonModSettings {
  /// Cat size multiplier, clamped 0.6–1.6 by the mod runtime.
  final double sizeScale;

  /// Random-play frequency multiplier, clamped 0.25–4. 2 = twice as
  /// often (delay halved), 0.5 = half as often.
  final double playFrequency;

  /// Behaviour weight overrides by animation name (hang, peek, jump,
  /// stretch, scratch, pounce, roll, sitTail, lookAround, shake).
  final Map<String, int> weights;

  /// Enabled animation names; null = all enabled.
  final Set<String>? animations;

  const SharbonModSettings({
    this.sizeScale = 1,
    this.playFrequency = 1,
    this.weights = const {},
    this.animations,
  });

  static const SharbonModSettings defaults = SharbonModSettings();

  static const Set<String> knownAnimations = {
    'hang',
    'peek',
    'jump',
    'stretch',
    'scratch',
    'pounce',
    'roll',
    'sitTail',
    'lookAround',
    'shake',
    'happyHop',
  };

  bool animationEnabled(String name) =>
      animations == null || animations!.contains(name);

  @override
  bool operator ==(Object other) =>
      other is SharbonModSettings &&
      other.sizeScale == sizeScale &&
      other.playFrequency == playFrequency &&
      other.weights.length == weights.length &&
      other.weights.entries.every((e) => weights[e.key] == e.value) &&
      other.animations?.length == animations?.length &&
      (animations == null ||
          animations!.every((a) => other.animations?.contains(a) ?? false));

  @override
  int get hashCode => Object.hash(
      sizeScale,
      playFrequency,
      Object.hashAll(weights.entries.map((e) => Object.hash(e.key, e.value))),
      animations == null ? null : Object.hashAll(animations!));
}

class SharbonEngine {
  final SharbonConfig config;
  final Random _random;
  final SharbonTimerFactory _timerFactory;

  SharbonEngine({
    this.config = const SharbonConfig(),
    Random? random,
    SharbonTimerFactory? timerFactory,
  })  : _random = random ?? Random(),
        _timerFactory = timerFactory ?? _realTimerFactory;

  final StreamController<SharbonSnapshot> _controller =
      StreamController<SharbonSnapshot>.broadcast();

  /// Emits on every state/phase/position change. Read [snapshot] for the
  /// current value synchronously; the stream is for change notification.
  Stream<SharbonSnapshot> get snapshots => _controller.stream;

  SharbonState _state = SharbonState.sleeping;
  SharbonPhase _phase = SharbonPhase.steady;
  SharbonSpot _spot = SharbonSpot.home;
  SharbonPoint _point = SharbonPoint.home;
  SharbonPoint? _fromPoint;
  bool _facingLeft = true;
  int _sequence = 0;
  bool _disposed = false;

  // Inputs.
  bool _playing = false;
  bool _hasTrack = false;
  bool _folded = false;
  bool _busy = false;
  bool _connecting = false;
  bool _enabled = true;
  bool _reduceMotion = false;
  bool _foreground = true;
  bool _modalOpen = false;
  bool _typing = false;
  bool _scrollingFast = false;

  SharbonModSettings _modSettings = SharbonModSettings.defaults;
  SharbonModSettings get modSettings => _modSettings;

  /// Apply import-settings charbon mod settings (or defaults when the
  /// mod is disabled/removed). Reschedules random play at new cadence.
  void applyModSettings(SharbonModSettings settings) {
    if (_disposed || settings == _modSettings) return;
    _modSettings = settings;
    _cancelRandomPlayTimer();
    _maybeScheduleRandomPlay();
  }

  bool _awakeHoldActive = false;
  SharbonState? _lastPlayState;
  SharbonSpot _escapeSpot = SharbonSpot.right;
  SharbonSpot _prePlaySpot = SharbonSpot.home;
  SharbonPoint _prePlayPoint = SharbonPoint.home;

  SharbonTimerHandle? _phaseTimer;
  SharbonTimerHandle? _sleepTimer;
  SharbonTimerHandle? _randomPlayTimer;

  SharbonSnapshot get snapshot => SharbonSnapshot(
        state: _state,
        phase: _phase,
        spot: _spot,
        point: _point,
        fromPoint: _fromPoint,
        facingLeft: _facingLeft,
        visible: _enabled && _phase != SharbonPhase.absent,
        enabled: _enabled,
        sequence: _sequence,
      );

  SharbonState get state => _state;
  SharbonState? get lastPlayState => _lastPlayState;
  bool get isDisposed => _disposed;

  // ---------------------------------------------------------------- inputs

  void setPlayback({required bool playing, bool hasTrack = true}) {
    if (_disposed) return;
    if (playing == _playing && hasTrack == _hasTrack) return;
    final wasPlaying = _playing;
    _playing = playing;
    _hasTrack = hasTrack;
    var interrupted = false;
    if (playing) {
      _cancelSleepTimer();
      interrupted = _interruptTransientForBase();
    } else if (wasPlaying && hasTrack) {
      // Paused: rest awake, sleep after "paused long".
      _awakeHoldActive = true;
      _scheduleSleep(config.pausedSleepDelay);
    }
    _applyBase(force: interrupted);
  }

  void setFolded(bool folded) {
    if (_disposed || folded == _folded) return;
    _folded = folded;
    final interrupted = folded && _interruptTransientForBase();
    _applyBase(force: interrupted);
  }

  void setBusy(bool busy) {
    if (_disposed || busy == _busy) return;
    _busy = busy;
    final interrupted = busy && _interruptTransientForBase();
    _applyBase(force: interrupted);
  }

  void setConnecting(bool connecting) {
    if (_disposed || connecting == _connecting) return;
    _connecting = connecting;
    final interrupted = connecting && _interruptTransientForBase();
    _applyBase(force: interrupted);
  }

  /// Random-play gates. Closing a gate does not cancel a pending play;
  /// when the timer fires behind a closed gate it retries after
  /// [SharbonConfig.randomPlayGateRetry] (so fast scrolling does not
  /// push play away forever).
  void setPlayGates({
    bool? foreground,
    bool? modalOpen,
    bool? typing,
    bool? scrollingFast,
  }) {
    if (_disposed) return;
    _foreground = foreground ?? _foreground;
    _modalOpen = modalOpen ?? _modalOpen;
    _typing = typing ?? _typing;
    _scrollingFast = scrollingFast ?? _scrollingFast;
  }

  bool get _playGatesOpen =>
      _foreground && !_modalOpen && !_typing && !_scrollingFast;

  void setReduceMotion(bool reduceMotion) {
    if (_disposed || reduceMotion == _reduceMotion) return;
    _reduceMotion = reduceMotion;
    if (reduceMotion) {
      _cancelRandomPlayTimer();
      // No play under reduce-motion: finish any play/run instantly.
      // madEscape is left alone — he still comes back, just statically.
      if (_state == SharbonState.hangTop ||
          _state == SharbonState.peekBottom ||
          _state == SharbonState.jumpVoid ||
          _state == SharbonState.fingerRun ||
          _state == SharbonState.reenter ||
          _isInPlace(_state)) {
        _cancelPhaseTimer();
        _holdAwake();
        _applyBase(force: true);
      }
    } else {
      _maybeScheduleRandomPlay();
    }
  }

  void setEnabled(bool enabled) {
    if (_disposed || enabled == _enabled) return;
    _enabled = enabled;
    if (!enabled) {
      _cancelPhaseTimer();
      _cancelSleepTimer();
      _cancelRandomPlayTimer();
      _emit(); // visible flips off; state is remembered
    } else {
      _applyBase(force: true);
    }
  }

  /// The user touched Sharbon himself. [finger] is the normalised touch
  /// point; awake, he runs away from it. Sleeping, he wakes mad, stares
  /// 600ms, escapes off the nearest edge, stays away 2–4s, then walks
  /// back in at a different place. Touches during a transient sequence
  /// (or while disabled/absent) are ignored.
  void touch({SharbonPoint? finger}) {
    if (_disposed || !_enabled) return;
    if (snapshot.isTransient) return;
    if (_state == SharbonState.sleeping) {
      if (_reduceMotion) {
        // Static only: he simply wakes and rests.
        _holdAwake();
        _applyBase(force: true);
        return;
      }
      _startMadEscape();
      return;
    }
    if (_reduceMotion) {
      _holdAwake();
      return;
    }
    _startFingerRun(finger ?? _point);
  }

  /// Happy hop, e.g. download complete. No-op while sleeping,
  /// transient, disabled or reduce-motion.
  void celebrate() {
    if (_disposed || !_enabled || _reduceMotion) return;
    if (snapshot.isTransient || _state == SharbonState.sleeping) return;
    if (!_modSettings.animationEnabled('happyHop')) return;
    _startInPlace(SharbonState.happyHop);
  }

  static bool _isInPlace(SharbonState s) => switch (s) {
        SharbonState.stretchYawn ||
        SharbonState.scratch ||
        SharbonState.pounce ||
        SharbonState.roll ||
        SharbonState.sitTail ||
        SharbonState.lookAround ||
        SharbonState.shake ||
        SharbonState.happyHop =>
          true,
        _ => false,
      };

  /// Run an in-place animation where he is, then return to base.
  void _startInPlace(SharbonState animation) {
    _cancelRandomPlayTimer();
    _prePlaySpot = _spot;
    _prePlayPoint = _point;
    _state = animation;
    _phase = SharbonPhase.steady;
    _fromPoint = null;
    _emit();
    _after(config.animationDuration(animation), () {
      _spot = _prePlaySpot;
      _point = _prePlayPoint;
      _state = SharbonState.resting;
      _phase = SharbonPhase.steady;
      _applyBase(force: true);
    });
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _cancelPhaseTimer();
    _cancelSleepTimer();
    _cancelRandomPlayTimer();
    unawaited(_controller.close());
  }

  // ------------------------------------------------------------- base state

  SharbonState get _baseState {
    if (_folded) return SharbonState.catchDroplet;
    if (_busy) return SharbonState.thinking;
    if (_connecting) return SharbonState.sniffing;
    if (_playing) return SharbonState.walkProgress;
    if (_awakeHoldActive) return SharbonState.resting;
    return SharbonState.sleeping;
  }

  /// Move to the base state unless a transient sequence owns Sharbon.
  void _applyBase({bool force = false}) {
    if (_disposed || !_enabled) return;
    if (!force && snapshot.isTransient) return;
    final base = _baseState;
    if (!force && base == _state && _phase == SharbonPhase.steady) {
      _maybeScheduleRandomPlay();
      return;
    }
    final wasSleeping = _state == SharbonState.sleeping;
    _state = base;
    _phase = SharbonPhase.steady;
    _fromPoint = null;
    // Wake-up stretch+yawn: leaving sleep for an awake resting base.
    // Playing/folded/busy skip it — he goes straight to work.
    if (wasSleeping &&
        base == SharbonState.resting &&
        !_reduceMotion &&
        _modSettings.animationEnabled('stretch')) {
      _startInPlace(SharbonState.stretchYawn);
      return;
    }
    switch (base) {
      case SharbonState.walkProgress:
        _spot = SharbonSpot.progress;
        _facingLeft = false; // walks with the playhead
      case SharbonState.catchDroplet:
        _spot = SharbonSpot.droplet;
        _point = const SharbonPoint(0.84, 0.82);
        _facingLeft = false;
      case SharbonState.thinking:
      case SharbonState.sniffing:
        if (_spot == SharbonSpot.progress || _spot == SharbonSpot.droplet) {
          _spot = SharbonSpot.home;
          _point = SharbonPoint.home;
        }
      case SharbonState.resting:
      case SharbonState.sleeping:
        if (_spot == SharbonSpot.progress ||
            _spot == SharbonSpot.droplet ||
            _spot == SharbonSpot.top ||
            _spot == SharbonSpot.bottom) {
          _spot = SharbonSpot.home;
          _point = SharbonPoint.home;
        }
        _facingLeft = true;
      default:
        break;
    }
    _emit();
    _maybeScheduleRandomPlay();
  }

  /// Folded/busy/connecting/playing take over from play, fingerRun and
  /// reenter — but never from madEscape.
  bool _interruptTransientForBase() {
    if (_state == SharbonState.hangTop ||
        _state == SharbonState.peekBottom ||
        _state == SharbonState.jumpVoid ||
        _state == SharbonState.fingerRun ||
        _state == SharbonState.reenter ||
        _isInPlace(_state)) {
      _cancelPhaseTimer();
      _state = SharbonState.resting; // placeholder; _applyBase decides
      _phase = SharbonPhase.steady;
      _fromPoint = null;
      return true;
    }
    return false;
  }

  void _holdAwake() {
    _awakeHoldActive = true;
    if (!_playing) _scheduleSleep(config.awakeHold);
  }

  void _scheduleSleep(Duration delay) {
    _cancelSleepTimer();
    _sleepTimer = _timerFactory(delay, () {
      _sleepTimer = null;
      _awakeHoldActive = false;
      _applyBase();
    });
  }

  // -------------------------------------------------------------- sequences

  void _startMadEscape() {
    _cancelRandomPlayTimer();
    _cancelSleepTimer();
    _awakeHoldActive = false;
    _state = SharbonState.madEscape;
    _phase = SharbonPhase.madStare;
    _fromPoint = null;
    _facingLeft = true; // looking at the user
    _emit();
    _after(config.madStare, () {
      _phase = SharbonPhase.escaping;
      _escapeSpot = _point.x < 0.5 ? SharbonSpot.left : SharbonSpot.right;
      _facingLeft = _escapeSpot == SharbonSpot.left;
      _point = SharbonPoint(
          _escapeSpot == SharbonSpot.left ? -0.18 : 1.18, _point.y);
      _emit();
      _after(config.escapeRun, () {
        _phase = SharbonPhase.absent;
        _emit();
        _after(_randomBetween(config.madAbsentMin, config.madAbsentMax),
            _startReenter);
      });
    });
  }

  void _startFingerRun(SharbonPoint finger) {
    _cancelRandomPlayTimer();
    _state = SharbonState.fingerRun;
    _phase = SharbonPhase.running;
    _fromPoint = null;
    // Run away from the finger: finger left of him → run right, and
    // vice versa. A dead-centre touch sends him to the farther edge.
    final runRight =
        finger.x < _point.x || (finger.x == _point.x && _point.x < 0.5);
    _spot = runRight ? SharbonSpot.right : SharbonSpot.left;
    _point = runRight ? SharbonPoint.right : SharbonPoint.left;
    _facingLeft = !runRight;
    _emit();
    _after(config.fingerRunTime, () {
      _phase = SharbonPhase.lookBack;
      _facingLeft = runRight; // look back toward the finger
      _emit();
      _after(config.fingerLookBack, () {
        _holdAwake();
        _state = SharbonState.resting;
        _phase = SharbonPhase.steady;
        _applyBase(force: true);
      });
    });
  }

  /// Walk back in from a different edge/place than he left by.
  void _startReenter() {
    final candidates = <SharbonSpot>[
      SharbonSpot.left,
      SharbonSpot.right,
      SharbonSpot.home,
    ]..removeWhere((s) => s == _escapeSpot || s == _spot);
    final spot = candidates[_random.nextInt(candidates.length)];
    _spot = spot;
    _point = switch (spot) {
      SharbonSpot.left => SharbonPoint.left,
      SharbonSpot.right => SharbonPoint.right,
      _ => SharbonPoint.home,
    };
    final fromLeft = spot == SharbonSpot.left;
    _fromPoint = SharbonPoint(fromLeft ? -0.18 : 1.18, _point.y);
    _facingLeft = !fromLeft;
    _state = SharbonState.reenter;
    _phase = SharbonPhase.entering;
    _emit();
    _after(config.reenterWalk, () {
      _fromPoint = null;
      _holdAwake();
      _state = SharbonState.resting;
      _phase = SharbonPhase.steady;
      _applyBase(force: true);
    });
  }

  // ------------------------------------------------------------ random play

  bool get _playEligible =>
      _enabled &&
      !_reduceMotion &&
      (_state == SharbonState.resting || _state == SharbonState.walkProgress);

  void _maybeScheduleRandomPlay() {
    if (_randomPlayTimer?.isActive ?? false) return;
    if (!_playEligible) return;
    var delay = _randomBetween(config.randomPlayMin, config.randomPlayMax);
    final freq = _modSettings.playFrequency;
    if (freq > 0 && freq != 1) {
      delay = Duration(
          milliseconds:
              (delay.inMilliseconds / freq).round().clamp(5000, 600000));
    }
    _randomPlayTimer = _timerFactory(delay, _onRandomPlayTimer);
  }

  void _onRandomPlayTimer() {
    _randomPlayTimer = null;
    if (_disposed || !_enabled || _reduceMotion) return;
    if (!_playEligible) return; // rescheduled on next awake entry
    if (!_playGatesOpen) {
      _randomPlayTimer =
          _timerFactory(config.randomPlayGateRetry, _onRandomPlayTimer);
      return;
    }
    _startRandomPlay();
  }

  /// Weighted hang/peek/jump, never the same play twice in a row.
  int _weight(String name, int fallback) => _modSettings.animationEnabled(name)
      ? (_modSettings.weights[name] ?? fallback)
      : 0;

  SharbonState _pickPlay() {
    final options = <(SharbonState, int)>[
      (SharbonState.hangTop, _weight('hang', config.hangWeight)),
      (SharbonState.peekBottom, _weight('peek', config.peekWeight)),
      (SharbonState.jumpVoid, _weight('jump', config.jumpWeight)),
      // In-place plays only from resting: while walking the progress
      // stream he keeps walking (hang/peek/jump already interrupt it).
      if (_state == SharbonState.resting) ...[
        (SharbonState.stretchYawn, _weight('stretch', config.stretchWeight)),
        (SharbonState.scratch, _weight('scratch', config.scratchWeight)),
        (SharbonState.pounce, _weight('pounce', config.pounceWeight)),
        (SharbonState.roll, _weight('roll', config.rollWeight)),
        (SharbonState.sitTail, _weight('sitTail', config.sitTailWeight)),
        (
          SharbonState.lookAround,
          _weight('lookAround', config.lookAroundWeight)
        ),
        (SharbonState.shake, _weight('shake', config.shakeWeight)),
      ],
    ]..removeWhere((o) => o.$1 == _lastPlayState || o.$2 <= 0);
    if (options.isEmpty) return SharbonState.sitTail;
    final total = options.fold<int>(0, (sum, o) => sum + o.$2);
    var roll = _random.nextInt(total);
    for (final (state, weight) in options) {
      if (roll < weight) return state;
      roll -= weight;
    }
    return options.last.$1;
  }

  void _startRandomPlay() {
    final play = _pickPlay();
    _lastPlayState = play;
    switch (play) {
      case SharbonState.hangTop:
        _startHangOrPeek(hang: true);
      case SharbonState.peekBottom:
        _startHangOrPeek(hang: false);
      case SharbonState.jumpVoid:
        _startJumpVoid();
      default:
        _startInPlace(play);
        break;
    }
  }

  void _startHangOrPeek({required bool hang}) {
    _prePlaySpot = _spot;
    _prePlayPoint = _point;
    final x = 0.2 + _random.nextInt(61) / 100; // 0.20…0.80
    final total = _randomBetween(config.playMin, config.playMax);
    _state = hang ? SharbonState.hangTop : SharbonState.peekBottom;
    _phase = SharbonPhase.enteringPlay;
    _spot = hang ? SharbonSpot.top : SharbonSpot.bottom;
    _point = SharbonPoint(x, hang ? 0.0 : 1.0);
    _fromPoint = SharbonPoint(x, hang ? -0.22 : 1.22);
    _facingLeft = x > 0.5;
    _emit();
    _after(config.playEnterExit, () {
      _phase = SharbonPhase.holdingPlay;
      _fromPoint = null;
      _emit();
      final hold = total - config.playEnterExit * 2;
      _after(hold.isNegative ? Duration.zero : hold, () {
        _phase = SharbonPhase.exitingPlay;
        _point = SharbonPoint(x, hang ? -0.22 : 1.22);
        _emit();
        _after(config.playEnterExit, _finishPlay);
      });
    });
  }

  void _startJumpVoid() {
    _state = SharbonState.jumpVoid;
    _phase = SharbonPhase.exitingPlay;
    _fromPoint = null;
    _escapeSpot = _point.x < 0.5 ? SharbonSpot.left : SharbonSpot.right;
    _facingLeft = _escapeSpot == SharbonSpot.left;
    _point =
        SharbonPoint(_escapeSpot == SharbonSpot.left ? -0.18 : 1.18, _point.y);
    _emit();
    _after(config.jumpExit, () {
      _phase = SharbonPhase.absent;
      _emit();
      _after(_randomBetween(config.jumpAbsentMin, config.jumpAbsentMax),
          _startReenter);
    });
  }

  void _finishPlay() {
    _fromPoint = null;
    // Deliberately no _holdAwake(): random play must not push back the
    // paused-long sleep deadline, or he would play forever and never
    // sleep. If the deadline passed during play, he sleeps now.
    // He vanished up/down; restore where he was before the play and
    // fade back in there (brief absent phase) instead of sliding
    // across the screen from the edge.
    _spot = _prePlaySpot;
    _point = _prePlayPoint;
    _fromPoint = _point;
    _state = SharbonState.resting;
    _phase = SharbonPhase.absent;
    _emit();
    _after(const Duration(milliseconds: 300), () {
      if (_state != SharbonState.resting || _phase != SharbonPhase.absent) {
        return; // something else took over meanwhile
      }
      _fromPoint = null;
      _applyBase(force: true);
    });
  }

  // ---------------------------------------------------------------- helpers

  Duration _randomBetween(Duration min, Duration max) {
    final spanMs = max.inMilliseconds - min.inMilliseconds;
    if (spanMs <= 0) return min;
    return min + Duration(milliseconds: _random.nextInt(spanMs + 1));
  }

  void _after(Duration delay, void Function() callback) {
    _cancelPhaseTimer();
    _phaseTimer = _timerFactory(delay, () {
      _phaseTimer = null;
      if (_disposed || !_enabled) return;
      callback();
    });
  }

  void _cancelPhaseTimer() {
    _phaseTimer?.cancel();
    _phaseTimer = null;
  }

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
  }

  void _cancelRandomPlayTimer() {
    _randomPlayTimer?.cancel();
    _randomPlayTimer = null;
  }

  void _emit() {
    _sequence++;
    if (!_controller.isClosed) _controller.add(snapshot);
  }
}
