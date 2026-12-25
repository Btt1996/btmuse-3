import 'package:btmu/app/providers/app_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the imported font applies. A UI preference only.
/// big: song names and large writing. small: small titles and labels.
enum FontScope {
  whole,
  small,
  big;

  static const _key = 'btmus_font_scope';
  static FontScope current = FontScope.whole;

  static Future<void> load(ProviderContainer container) async {
    final saved = (await SharedPreferences.getInstance()).getString(_key);
    current = FontScope.values.asNameMap()[saved] ?? FontScope.whole;
    _rebuild(container);
  }

  static Future<void> select(
      FontScope scope, ProviderContainer container) async {
    current = scope;
    _rebuild(container);
    await (await SharedPreferences.getInstance()).setString(_key, scope.name);
  }

  // Marks the theme's watcher dirty; the font itself does not change.
  static void _rebuild(ProviderContainer container) {
    final font = container.read(customFontFamilyProvider.notifier);
    final family = font.state;
    if (family == null) return;
    font.state = null;
    font.state = family;
  }
}
