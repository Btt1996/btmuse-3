import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/widgets.dart';

/// Shell-level scroll activity bus (Btmus 4.2 performance).
///
/// The living-sea shader and Charbon's ticker are decorative: while the
/// user is actively scrolling a list on an A12-class GPU they are paused
/// so the scroll itself keeps every frame. Nothing above them repaints
/// for the pause, and the sea resumes exactly where its drift clock left
/// off (the ticker clamps resume gaps).
final ValueNotifier<bool> bttScrollActive = ValueNotifier<bool>(false);

int _activeScrolls = 0;

/// Wire into the shell's existing [NotificationListener] — call for every
/// [ScrollNotification] and return false so other listeners still run.
bool noteScrollNotification(ScrollNotification n) {
  if (n is ScrollStartNotification) {
    _activeScrolls++;
    if (!bttScrollActive.value) bttScrollActive.value = true;
  } else if (n is ScrollEndNotification) {
    if (_activeScrolls > 0) _activeScrolls--;
    if (_activeScrolls == 0 && bttScrollActive.value) {
      bttScrollActive.value = false;
    }
  } else if (n is UserScrollNotification &&
      n.direction == ScrollDirection.idle &&
      _activeScrolls == 0 &&
      bttScrollActive.value) {
    bttScrollActive.value = false;
  }
  return false;
}
