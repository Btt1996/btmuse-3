import 'dart:async';

/// What a burst of earphone-button presses means (3.2, Android).
enum EarphoneClickAction {
  /// One press: play or pause.
  togglePlayPause,

  /// Two presses: the next song.
  nextTrack,

  /// Three presses — Ahmed's "fast move forward song": jump forward
  /// inside the song. Four or more presses clamp to this, so an
  /// enthusiastic burst can never do something stranger than triple.
  seekForward30,
}

/// Counts media-button presses in a short window and reports one
/// action when the window closes.
///
/// Android delivers every headset-hook press to the app raw, so the
/// app must disambiguate itself; iOS already does it in the operating
/// system and never sees this counter. The unavoidable price, stated
/// in Settings: a single press waits [window] in case a second press
/// is coming. Dedicated next/previous keycodes never come here — the
/// handler acts on those at once.
///
/// The scheduler is injectable so tests drive a fake clock instead of
/// waiting real milliseconds.
class EarphoneClickCounter {
  static const Duration defaultWindow = Duration(milliseconds: 450);

  final Duration window;
  final void Function(EarphoneClickAction action) onAction;
  final void Function() Function(Duration delay, void Function() run) _schedule;

  int _presses = 0;
  void Function()? _cancelPending;

  EarphoneClickCounter({
    required this.onAction,
    this.window = defaultWindow,
    void Function() Function(Duration delay, void Function() run)? schedule,
  }) : _schedule = schedule ?? _timerSchedule;

  static void Function() _timerSchedule(Duration delay, void Function() run) {
    final timer = Timer(delay, run);
    return timer.cancel;
  }

  /// Presses counted in the open window, 0 when idle. For tests.
  int get pendingPresses => _presses;

  /// One media-button press. Each press re-arms the window, so the
  /// action fires [window] after the last press of the burst.
  void press() {
    _presses++;
    _cancelPending?.call();
    _cancelPending = _schedule(window, _fire);
  }

  /// Drops a pending burst without acting (a dedicated next/previous
  /// key arrived, playback stopped, the handler is going away).
  void cancel() {
    _cancelPending?.call();
    _cancelPending = null;
    _presses = 0;
  }

  void _fire() {
    final presses = _presses;
    _presses = 0;
    _cancelPending = null;
    if (presses <= 0) return;
    onAction(switch (presses) {
      1 => EarphoneClickAction.togglePlayPause,
      2 => EarphoneClickAction.nextTrack,
      _ => EarphoneClickAction.seekForward30,
    });
  }
}
