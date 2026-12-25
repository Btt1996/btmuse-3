import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ahmed audit 2026-12-25, item 16: low-resources mode.
///
/// One shared switch every animated surface reads. When [low] is true:
/// oil/sea animations freeze (static gradients), Charbon reduces to one
/// simple animation, RAM readout pauses, cover decode shrinks. Only the
/// play/pause button keeps its animation (Ahmed's law).
class BtResourceMode {
  BtResourceMode._();

  static const String prefsKey = 'bt_low_resources';

  /// True = low-resources mode ON.
  static final ValueNotifier<bool> low = ValueNotifier<bool>(false);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      low.value = prefs.getBool(prefsKey) ?? false;
    } catch (_) {
      // Never let a prefs failure kill startup.
    }
  }

  static Future<void> setLow(bool value) async {
    low.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, value);
    } catch (_) {}
  }
}

/// Ahmed audit 2026-12-25, item 18: theme choice from the top-right
/// sun/moon control. Stored as 'dark' | 'light' | 'system'.
class BtThemeChoice {
  BtThemeChoice._();

  static const String prefsKey = 'bt_theme_choice';

  static final ValueNotifier<String> choice =
      ValueNotifier<String>('dark');

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(prefsKey);
      if (saved == 'dark' || saved == 'light' || saved == 'system') {
        choice.value = saved!;
      }
    } catch (_) {}
  }

  static Future<void> setChoice(String value) async {
    choice.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, value);
    } catch (_) {}
  }
}
