import 'dart:math';

import 'package:btmu/app/sharbon/sharbon_engine.dart';
import 'package:btmu/app/sharbon/sharbon_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Btmus 4.0 Phase 1 — Sharbon engine (architecture §3).
// Deterministic: fake timer scheduler + stub/seeded Random.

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

class FakeScheduler {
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

/// Random whose nextInt returns queued values (mod max), then 0 —
/// so durations land on their minimum and weighted picks are exact.
class StubRandom implements Random {
  final List<int> _queue;
  StubRandom([List<int> queue = const []]) : _queue = List.of(queue);
  @override
  int nextInt(int max) {
    final value = _queue.isEmpty ? 0 : _queue.removeAt(0);
    return value % max;
  }

  @override
  double nextDouble() => 0;
  @override
  bool nextBool() => false;
}

void main() {
  late FakeScheduler scheduler;
  late SharbonEngine engine;

  SharbonEngine make({Random? random}) {
    scheduler = FakeScheduler();
    engine = SharbonEngine(
      random: random ?? StubRandom(),
      timerFactory: scheduler.call,
    );
    addTearDown(engine.dispose);
    return engine;
  }

  group('base states', () {
    test('starts sleeping at home, visible', () {
      make();
      expect(engine.state, SharbonState.sleeping);
      expect(engine.snapshot.visible, isTrue);
      expect(engine.snapshot.spot, SharbonSpot.home);
    });

    test('playing walks progress, pause rests, paused long sleeps', () {
      make();
      engine.setPlayback(playing: true);
      expect(engine.state, SharbonState.walkProgress);
      engine.setPlayback(playing: false);
      expect(engine.state, SharbonState.resting);
      scheduler.advance(const Duration(seconds: 179));
      expect(engine.state, SharbonState.resting);
      scheduler.advance(const Duration(seconds: 2));
      expect(engine.state, SharbonState.sleeping);
    });

    test('folded catches droplet, unfold returns to base', () {
      make();
      engine.setFolded(true);
      expect(engine.state, SharbonState.catchDroplet);
      engine.setFolded(false);
      expect(engine.state, SharbonState.sleeping);
    });

    test(
        'busy thinks, connecting sniffs, priority folded > busy > '
        'connecting > playing', () {
      make();
      engine.setPlayback(playing: true);
      engine.setConnecting(true);
      expect(engine.state, SharbonState.sniffing);
      engine.setBusy(true);
      expect(engine.state, SharbonState.thinking);
      engine.setFolded(true);
      expect(engine.state, SharbonState.catchDroplet);
      engine.setFolded(false);
      expect(engine.state, SharbonState.thinking);
      engine.setBusy(false);
      expect(engine.state, SharbonState.sniffing);
      engine.setConnecting(false);
      expect(engine.state, SharbonState.walkProgress);
    });

    test('setters are idempotent (no sequence bump on repeat)', () {
      make();
      engine.setPlayback(playing: true);
      final seq = engine.snapshot.sequence;
      engine.setPlayback(playing: true);
      engine.setFolded(false);
      expect(engine.snapshot.sequence, seq);
    });
  });

  group('mad escape', () {
    test(
        'touch sleeping: mad 600ms, escape, absent 2-4s, reenter '
        'at a different place, then rest awake', () {
      make(); // stub random: absent = minimum 2s
      final before = engine.snapshot.spot;
      engine.touch();
      expect(engine.state, SharbonState.madEscape);
      expect(engine.snapshot.phase, SharbonPhase.madStare);
      expect(engine.snapshot.visible, isTrue);

      scheduler.advance(const Duration(milliseconds: 599));
      expect(engine.snapshot.phase, SharbonPhase.madStare);
      scheduler.advance(const Duration(milliseconds: 1));
      expect(engine.snapshot.phase, SharbonPhase.escaping);
      // Home is right of centre, so he escapes right, off-screen.
      expect(engine.snapshot.point.x, greaterThan(1));

      scheduler.advance(const Duration(milliseconds: 500));
      expect(engine.snapshot.phase, SharbonPhase.absent);
      expect(engine.snapshot.visible, isFalse);

      scheduler.advance(const Duration(milliseconds: 1999));
      expect(engine.state, SharbonState.madEscape);
      scheduler.advance(const Duration(milliseconds: 1));
      expect(engine.state, SharbonState.reenter);
      expect(engine.snapshot.phase, SharbonPhase.entering);
      // Different place than he slept, and not the escape edge (right).
      expect(engine.snapshot.spot, isNot(before));
      expect(engine.snapshot.spot, SharbonSpot.left);
      expect(engine.snapshot.fromPoint!.x, lessThan(0));

      scheduler.advance(const Duration(milliseconds: 900));
      expect(engine.state, SharbonState.resting);
      expect(engine.snapshot.spot, SharbonSpot.left);

      // Awake hold expires → back to sleep, still at the new place.
      scheduler.advance(const Duration(seconds: 181));
      expect(engine.state, SharbonState.sleeping);
      expect(engine.snapshot.spot, SharbonSpot.left);
    });

    test(
        'absent duration stays within 2-4s across seeds, reenter '
        'never from the escape edge', () {
      for (var seed = 0; seed < 25; seed++) {
        final e = SharbonEngine(
          random: Random(seed),
          timerFactory: (scheduler = FakeScheduler()).call,
        );
        e.touch();
        scheduler.advance(const Duration(milliseconds: 1100));
        expect(e.snapshot.phase, SharbonPhase.absent, reason: 'seed $seed');
        scheduler.advance(const Duration(milliseconds: 1999));
        expect(e.state, SharbonState.madEscape, reason: 'seed $seed');
        var absentMs = 1999;
        while (e.state == SharbonState.madEscape && absentMs < 5000) {
          scheduler.advance(const Duration(milliseconds: 50));
          absentMs += 50;
        }
        expect(absentMs, inInclusiveRange(2000, 4050), reason: 'seed $seed');
        expect(e.state, SharbonState.reenter, reason: 'seed $seed');
        expect(e.snapshot.spot, isNot(SharbonSpot.right), reason: 'seed $seed');
        e.dispose();
      }
    });

    test('touch during mad escape / absent is ignored', () {
      make();
      engine.touch();
      engine.touch();
      expect(engine.snapshot.phase, SharbonPhase.madStare);
      scheduler.advance(const Duration(milliseconds: 1100));
      expect(engine.snapshot.phase, SharbonPhase.absent);
      engine.touch();
      expect(engine.state, SharbonState.madEscape);
    });

    test(
        'playing during absence does not cancel the return; '
        'he reenters then walks progress', () {
      make();
      engine.touch();
      scheduler.advance(const Duration(milliseconds: 1100));
      engine.setPlayback(playing: true);
      expect(engine.state, SharbonState.madEscape);
      scheduler.advance(const Duration(seconds: 2));
      expect(engine.state, SharbonState.reenter);
      scheduler.advance(const Duration(milliseconds: 900));
      expect(engine.state, SharbonState.walkProgress);
    });
  });

  group('finger run', () {
    test('touch awake runs away from the finger, looks back, rests', () {
      make();
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false); // resting at home (right side)
      expect(engine.state, SharbonState.resting);
      // Finger to his left → run right.
      engine.touch(finger: const SharbonPoint(0.5, 0.78));
      expect(engine.state, SharbonState.fingerRun);
      expect(engine.snapshot.phase, SharbonPhase.running);
      expect(engine.snapshot.spot, SharbonSpot.right);
      expect(engine.snapshot.facingLeft, isFalse);
      scheduler.advance(const Duration(milliseconds: 650));
      expect(engine.snapshot.phase, SharbonPhase.lookBack);
      expect(engine.snapshot.facingLeft, isTrue); // back at the finger
      scheduler.advance(const Duration(milliseconds: 700));
      expect(engine.state, SharbonState.resting);
      // Finger to his right → run left.
      engine.touch(finger: const SharbonPoint(0.99, 0.78));
      expect(engine.snapshot.spot, SharbonSpot.left);
      expect(engine.snapshot.facingLeft, isTrue);
    });
  });

  group('random play', () {
    test('fires after 45-120s awake, weighted, never twice the same', () {
      make(random: Random(42));
      engine.setPlayback(playing: true); // walkProgress: awake, eligible
      final plays = <SharbonState>[];
      var previous = engine.state;
      // 40 minutes in 1s steps; play sequences complete inside steps,
      // transitions into a play state are recorded.
      for (var i = 0; i < 2400; i++) {
        scheduler.advance(const Duration(seconds: 1));
        final s = engine.state;
        if (s != previous &&
            (s == SharbonState.hangTop ||
                s == SharbonState.peekBottom ||
                s == SharbonState.jumpVoid)) {
          plays.add(s);
        }
        previous = s;
      }
      expect(plays.length, greaterThan(8));
      for (var i = 1; i < plays.length; i++) {
        expect(plays[i], isNot(plays[i - 1]),
            reason: 'play $i repeated: $plays');
      }
    });

    test('no random play while sleeping', () {
      make(random: Random(1));
      scheduler.advance(const Duration(minutes: 10));
      expect(engine.state, SharbonState.sleeping);
    });

    test('closed gate defers play, retry after gate opens', () {
      // Stub: delay = 45s min, pick roll 0 → hangTop.
      make();
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      engine.setPlayGates(modalOpen: true);
      scheduler.advance(const Duration(seconds: 60));
      expect(engine.state, SharbonState.resting);
      engine.setPlayGates(modalOpen: false);
      scheduler.advance(const Duration(seconds: 14));
      expect(engine.state, SharbonState.resting);
      scheduler.advance(const Duration(seconds: 2));
      expect(engine.state, SharbonState.hangTop);
    });

    test('hangTop: enters, holds, exits, total within 2-3s', () {
      make(); // stub: delay 45s, hang, x=0.20, total=2s min
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      scheduler.advance(const Duration(seconds: 45));
      expect(engine.state, SharbonState.hangTop);
      expect(engine.snapshot.phase, SharbonPhase.enteringPlay);
      expect(engine.snapshot.fromPoint!.y, lessThan(0));
      expect(engine.snapshot.point.y, 0);
      scheduler.advance(const Duration(milliseconds: 350));
      expect(engine.snapshot.phase, SharbonPhase.holdingPlay);
      scheduler.advance(const Duration(milliseconds: 1300));
      expect(engine.snapshot.phase, SharbonPhase.exitingPlay);
      scheduler.advance(const Duration(milliseconds: 350));
      expect(engine.state, SharbonState.resting);
      expect(engine.lastPlayState, SharbonState.hangTop);
    });

    test('jumpVoid: exits, absent 1-3s, reenters from another edge', () {
      // Queue: delay roll, pick roll 7 (hang3+peek3 → jump), absent min,
      // reenter spot pick.
      make(random: StubRandom([0, 7, 0, 0]));
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      scheduler.advance(const Duration(seconds: 45));
      expect(engine.state, SharbonState.jumpVoid);
      expect(engine.snapshot.phase, SharbonPhase.exitingPlay);
      scheduler.advance(const Duration(milliseconds: 450));
      expect(engine.snapshot.phase, SharbonPhase.absent);
      expect(engine.snapshot.visible, isFalse);
      scheduler.advance(const Duration(seconds: 1));
      expect(engine.state, SharbonState.reenter);
      expect(engine.snapshot.spot, isNot(SharbonSpot.right));
      scheduler.advance(const Duration(milliseconds: 900));
      expect(engine.state, SharbonState.resting);
    });

    test('playing interrupts random play into walkProgress', () {
      make();
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      scheduler.advance(const Duration(seconds: 45));
      expect(engine.state, SharbonState.hangTop);
      engine.setPlayback(playing: true);
      expect(engine.state, SharbonState.walkProgress);
    });

    test('folded interrupts play into catchDroplet', () {
      make();
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      scheduler.advance(const Duration(seconds: 45));
      expect(engine.state, SharbonState.hangTop);
      engine.setFolded(true);
      expect(engine.state, SharbonState.catchDroplet);
    });
  });

  group('reduce motion / enabled / dispose', () {
    test('reduce motion: touch sleeping just wakes to rest, no play', () {
      make(random: Random(3));
      engine.setReduceMotion(true);
      engine.touch();
      expect(engine.state, SharbonState.resting);
      scheduler.advance(const Duration(minutes: 2));
      expect(engine.state, SharbonState.resting);
    });

    test('reduce motion during play ends it immediately', () {
      make();
      engine.setPlayback(playing: true);
      engine.setPlayback(playing: false);
      scheduler.advance(const Duration(seconds: 45));
      expect(engine.state, SharbonState.hangTop);
      engine.setReduceMotion(true);
      expect(engine.state, SharbonState.resting);
    });

    test('disabled hides and ignores touch; re-enable restores base', () {
      make();
      engine.setEnabled(false);
      expect(engine.snapshot.visible, isFalse);
      engine.touch();
      expect(engine.state, SharbonState.sleeping);
      engine.setEnabled(true);
      expect(engine.snapshot.visible, isTrue);
      expect(engine.state, SharbonState.sleeping);
    });

    test('dispose cancels timers; later inputs are no-ops', () {
      make();
      engine.touch();
      engine.dispose();
      scheduler.advance(const Duration(minutes: 5));
      expect(engine.state, SharbonState.madEscape); // frozen at stare
      engine.setPlayback(playing: true);
      expect(engine.state, SharbonState.madEscape);
    });

    test('snapshot stream emits transitions in order', () async {
      make();
      final seen = <SharbonState>[];
      final sub = engine.snapshots.listen((s) => seen.add(s.state));
      engine.setPlayback(playing: true);
      engine.setFolded(true);
      engine.setFolded(false);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [
        SharbonState.walkProgress,
        SharbonState.catchDroplet,
        SharbonState.walkProgress,
      ]);
      await sub.cancel();
    });
  });

  group('overlay widget', () {
    testWidgets(
        'tap on Sharbon wakes him mad; tap elsewhere passes '
        'through to the UI below', (tester) async {
      final sched = FakeScheduler();
      final e = SharbonEngine(random: StubRandom(), timerFactory: sched.call);
      addTearDown(e.dispose);
      var tapsBelow = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => tapsBelow++,
                child: const ColoredBox(color: Colors.black),
              ),
              SharbonOverlay(engine: e, playing: false, folded: false),
            ],
          ),
        ),
      );
      await tester.pump();
      expect(e.state, SharbonState.sleeping);

      // Away from the cat (home is bottom-right): reaches the UI below.
      await tester.tapAt(const Offset(80, 80));
      await tester.pump();
      expect(tapsBelow, 1);
      expect(e.state, SharbonState.sleeping);

      // On the cat: 800x600 surface, home (0.82, 0.78) → (656, 468).
      await tester.tapAt(const Offset(656, 468));
      await tester.pump();
      expect(e.state, SharbonState.madEscape);
      expect(tapsBelow, 1); // disc consumed it, UI below untouched

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('folded prop drives catchDroplet, progress walks',
        (tester) async {
      final sched = FakeScheduler();
      final e = SharbonEngine(random: StubRandom(), timerFactory: sched.call);
      addTearDown(e.dispose);
      Widget app({required bool playing, required bool folded}) => MaterialApp(
            home: SharbonOverlay(
              engine: e,
              playing: playing,
              folded: folded,
              progress: 0.5,
            ),
          );
      await tester.pumpWidget(app(playing: true, folded: false));
      await tester.pump();
      expect(e.state, SharbonState.walkProgress);
      await tester.pumpWidget(app(playing: true, folded: true));
      await tester.pump();
      expect(e.state, SharbonState.catchDroplet);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
