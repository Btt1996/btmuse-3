import 'dart:math';

import 'package:btmu/app/sharbon/sharbon_engine.dart';
import 'package:btmu/features/mods/mod_runtime.dart';
import 'package:flutter_test/flutter_test.dart';

// Smooth Sharbon (2026-12-18): in-place animations, celebrate hook,
// charbon mod settings. Deterministic fake scheduler + stub random.

class _FakeTimer implements SharbonTimerHandle {
  final Duration due;
  final void Function() callback;
  bool _active = true;
  _FakeTimer(this.due, this.callback);
  @override
  void cancel() => _active = false;
  @override
  bool get isActive => _active;
}

class _Scheduler {
  Duration now = Duration.zero;
  final List<_FakeTimer> _timers = [];
  SharbonTimerHandle call(Duration delay, void Function() callback) {
    final timer = _FakeTimer(now + delay, callback);
    _timers.add(timer);
    return timer;
  }

  void advance(Duration step) {
    final target = now + step;
    while (true) {
      _FakeTimer? next;
      for (final t in _timers) {
        if (t.isActive && t.due <= target) {
          if (next == null || t.due < next.due) next = t;
        }
      }
      if (next == null) break;
      now = next.due;
      next._active = false;
      next.callback();
    }
    now = target;
  }
}

class _StubRandom implements Random {
  final List<int> _queue;
  _StubRandom([List<int> queue = const []]) : _queue = List.of(queue);
  @override
  int nextInt(int max) =>
      (_queue.isEmpty ? 0 : _queue.removeAt(0)) % max;
  @override
  double nextDouble() => 0;
  @override
  bool nextBool() => false;
}

void main() {
  late _Scheduler scheduler;
  late SharbonEngine engine;

  SharbonEngine make({Random? random}) {
    scheduler = _Scheduler();
    engine = SharbonEngine(
      random: random ?? _StubRandom(),
      timerFactory: scheduler.call,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  void restAwake() {
    engine.setPlayback(playing: true);
    engine.setPlayback(playing: false);
    expect(engine.state, SharbonState.resting);
  }

  test('celebrate happy-hops then returns to base; sleeping ignores', () {
    make();
    engine.celebrate();
    expect(engine.state, SharbonState.sleeping);
    restAwake();
    engine.celebrate();
    expect(engine.state, SharbonState.happyHop);
    scheduler.advance(const Duration(milliseconds: 1300));
    expect(engine.state, SharbonState.resting);
  });

  test('random play includes in-place animations from resting', () {
    // Delay roll 0 (45s), pick roll 8: hang3+peek3+jump2=8 → stretch.
    make(random: _StubRandom([0, 8]));
    restAwake();
    scheduler.advance(const Duration(seconds: 45));
    expect(engine.state, SharbonState.stretchYawn);
    scheduler.advance(const Duration(milliseconds: 2200));
    expect(engine.state, SharbonState.resting);
  });

  test('playing interrupts in-place animation', () {
    make(random: _StubRandom([0, 8]));
    restAwake();
    scheduler.advance(const Duration(seconds: 45));
    expect(engine.state, SharbonState.stretchYawn);
    engine.setPlayback(playing: true);
    expect(engine.state, SharbonState.walkProgress);
  });

  test('mod settings: disabled animations and weights steer picks', () {
    make(random: _StubRandom([0, 0]));
    engine.applyModSettings(const SharbonModSettings(
      animations: {'roll'},
      weights: {'roll': 5},
    ));
    restAwake();
    scheduler.advance(const Duration(seconds: 45));
    expect(engine.state, SharbonState.roll);
  });

  test('mod settings: playFrequency 4 fires play sooner', () {
    make();
    engine.applyModSettings(
        const SharbonModSettings(playFrequency: 4));
    restAwake();
    scheduler.advance(const Duration(seconds: 11));
    expect(engine.state, SharbonState.resting);
    scheduler.advance(const Duration(seconds: 1));
    expect(engine.state, SharbonState.hangTop);
  });

  test('parseCharbonSettings clamps and drops unknown names', () {
    final s = ModRuntime.parseCharbonSettings({
      'sizeScale': 9,
      'playFrequency': 0.01,
      'weights': {'roll': 99, 'bogus': 3, 'hang': -2},
      'animations': ['roll', 'nope', 'hang'],
    });
    expect(s.sizeScale, 1.6);
    expect(s.playFrequency, 0.25);
    expect(s.weights, {'roll': 20, 'hang': 0});
    expect(s.animations, {'roll', 'hang'});
    final bad = ModRuntime.parseCharbonSettings({'sizeScale': 'big'});
    expect(bad.sizeScale, 1);
    expect(bad.animations, isNull);
  });
}
