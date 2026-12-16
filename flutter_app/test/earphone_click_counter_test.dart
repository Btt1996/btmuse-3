import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/services/earphone_click_counter.dart';

// 3.2 Lane A: Android earphone presses, fake clock. One press
// play/pause, two next song, three +30 s inside the song, four or
// more clamp to triple. Dedicated next/previous keycodes never reach
// the counter (the handler acts at once and cancels any burst).
class _FakeClock {
  Duration now = Duration.zero;
  final List<({Duration at, void Function() run, bool Function() alive})>
  _jobs = [];

  void Function() schedule(Duration delay, void Function() run) {
    var alive = true;
    _jobs.add((at: now + delay, run: run, alive: () => alive));
    return () => alive = false;
  }

  void advance(Duration by) {
    now += by;
    final due = _jobs.where((j) => j.alive() && j.at <= now).toList();
    _jobs.removeWhere(due.contains);
    for (final job in due) {
      job.run();
    }
  }
}

void main() {
  late _FakeClock clock;
  late List<EarphoneClickAction> actions;
  late EarphoneClickCounter counter;

  setUp(() {
    clock = _FakeClock();
    actions = [];
    counter = EarphoneClickCounter(
      onAction: actions.add,
      schedule: clock.schedule,
    );
  });

  test('window is about 450 ms and a single press waits for it', () {
    expect(
      EarphoneClickCounter.defaultWindow,
      const Duration(milliseconds: 450),
    );
    counter.press();
    clock.advance(const Duration(milliseconds: 449));
    expect(actions, isEmpty);
    clock.advance(const Duration(milliseconds: 1));
    expect(actions, [EarphoneClickAction.togglePlayPause]);
  });

  test('two presses are the next song, never pause-then-play', () {
    counter.press();
    clock.advance(const Duration(milliseconds: 200));
    counter.press();
    clock.advance(const Duration(milliseconds: 450));
    expect(actions, [EarphoneClickAction.nextTrack]);
  });

  test('three presses jump forward in the song', () {
    for (var i = 0; i < 3; i++) {
      counter.press();
      clock.advance(const Duration(milliseconds: 150));
    }
    clock.advance(const Duration(milliseconds: 450));
    expect(actions, [EarphoneClickAction.seekForward30]);
  });

  test('four and five presses clamp to triple', () {
    for (var i = 0; i < 5; i++) {
      counter.press();
      clock.advance(const Duration(milliseconds: 100));
    }
    clock.advance(const Duration(milliseconds: 450));
    expect(actions, [EarphoneClickAction.seekForward30]);
  });

  test('each press re-arms the window from the last press', () {
    counter.press();
    clock.advance(const Duration(milliseconds: 400));
    counter.press();
    clock.advance(const Duration(milliseconds: 400));
    expect(actions, isEmpty);
    clock.advance(const Duration(milliseconds: 50));
    expect(actions, [EarphoneClickAction.nextTrack]);
  });

  test('bursts are independent', () {
    counter.press();
    clock.advance(const Duration(milliseconds: 450));
    counter.press();
    counter.press();
    clock.advance(const Duration(milliseconds: 450));
    expect(actions, [
      EarphoneClickAction.togglePlayPause,
      EarphoneClickAction.nextTrack,
    ]);
    expect(counter.pendingPresses, 0);
  });

  test('cancel drops a pending burst (dedicated key, stop, dispose)', () {
    counter.press();
    counter.press();
    counter.cancel();
    clock.advance(const Duration(seconds: 2));
    expect(actions, isEmpty);
    expect(counter.pendingPresses, 0);
  });
}
