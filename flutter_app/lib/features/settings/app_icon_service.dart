import 'package:flutter/services.dart';

/// One alternate app icon in the Change-icon registry.
///
/// [id] is the stable cross-platform key: iOS maps it to the
/// `AppIcon<PascalId>` asset-catalog set, Android to the
/// `.MainActivity<PascalId>` launcher alias and
/// `@mipmap/ic_launcher_<id>` resources. The native sides keep their
/// own id tables; `tool/generate_app_icons.py` generates the artwork
/// from the same list. Keep all four in sync.
class AppIconOption {
  const AppIconOption({
    required this.id,
    required this.name,
    required this.isDark,
    required this.dominantHex,
  });

  final String id;
  final String name;

  /// Dark six: white mark on a dark BT-palette ground.
  /// Bright six: #141413 mark on a bright/pale ground.
  final bool isDark;

  /// Dominant background colour, `#RRGGBB` (BT palette or a shade/tint
  /// of one palette colour).
  final String dominantHex;

  String get previewAsset => 'assets/icons/icon_$id.png';
}

/// The 12 alternate icons: 6 dark + 6 bright, same Btmus mark,
/// dominant colour from the BT palette (ivory #FAF9F5, deep black
/// #141413, BT blue #006491, terracotta #C04D36, warm neutral
/// #E5E1D6, gray brown #9E9688, Nintendo red #E60012).
const List<AppIconOption> appIconOptions = [
  // Dark six.
  AppIconOption(
      id: 'obsidian', name: 'Obsidian', isDark: true, dominantHex: '#141413'),
  AppIconOption(
      id: 'deep_harbour',
      name: 'Deep Harbour',
      isDark: true,
      dominantHex: '#002A3D'),
  AppIconOption(
      id: 'bt_blue', name: 'BT Blue', isDark: true, dominantHex: '#006491'),
  AppIconOption(
      id: 'ember', name: 'Ember', isDark: true, dominantHex: '#773022'),
  AppIconOption(
      id: 'crimson', name: 'Crimson', isDark: true, dominantHex: '#85000A'),
  AppIconOption(
      id: 'umber', name: 'Umber', isDark: true, dominantHex: '#4C4841'),
  // Bright six.
  AppIconOption(
      id: 'ivory', name: 'Ivory', isDark: false, dominantHex: '#FAF9F5'),
  AppIconOption(
      id: 'warm_neutral',
      name: 'Warm Neutral',
      isDark: false,
      dominantHex: '#E5E1D6'),
  AppIconOption(
      id: 'pale_harbour',
      name: 'Pale Harbour',
      isDark: false,
      dominantHex: '#C3D8DF'),
  AppIconOption(
      id: 'pale_terracotta',
      name: 'Pale Terracotta',
      isDark: false,
      dominantHex: '#ECD0C7'),
  AppIconOption(
      id: 'pale_rose',
      name: 'Pale Rose',
      isDark: false,
      dominantHex: '#F7D1D1'),
  AppIconOption(
      id: 'stone_mist',
      name: 'Stone Mist',
      isDark: false,
      dominantHex: '#CECAC1'),
];

List<AppIconOption> get darkAppIcons =>
    appIconOptions.where((o) => o.isDark).toList(growable: false);

List<AppIconOption> get brightAppIcons =>
    appIconOptions.where((o) => !o.isDark).toList(growable: false);

/// Outcome of an icon read/apply. Failure is a value, never a throw:
/// the platform can refuse (iOS alternate icons unsupported, Android
/// component toggle failure, channel missing in tests/desktop), and
/// the UI must say so honestly instead of pretending it applied.
class AppIconResult {
  const AppIconResult._({this.currentId, this.errorMessage});

  const AppIconResult.success(String? currentId) : this._(currentId: currentId);

  const AppIconResult.failure(String message) : this._(errorMessage: message);

  /// Registry id now in effect; null = the default (system) icon.
  /// Only meaningful when [isSuccess].
  final String? currentId;

  final String? errorMessage;

  bool get isSuccess => errorMessage == null;
}

/// `btmu/app_icon` platform channel wrapper.
///
/// Native contract (AppDelegate.swift / MainActivity.kt):
///   getCurrent -> String? registry id, null for the default icon
///   setIcon {name: String?} -> null on success; name null restores
///   the default icon. Errors arrive as PlatformException with a
///   human-readable message.
class AppIconService {
  AppIconService([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('btmu/app_icon');

  final MethodChannel _channel;

  Future<AppIconResult> getCurrent() async {
    try {
      final id = await _channel.invokeMethod<String>('getCurrent');
      if (id != null && !appIconOptions.any((o) => o.id == id)) {
        return AppIconResult.failure(
            'The system reports an unknown icon ("$id").');
      }
      return AppIconResult.success(id);
    } on PlatformException catch (e) {
      return AppIconResult.failure(
          e.message ?? 'Could not read the current icon.');
    } on MissingPluginException {
      return const AppIconResult.failure(
          'Changing the icon is not available on this platform.');
    }
  }

  /// Apply [id], or restore the default icon when [id] is null.
  Future<AppIconResult> setIcon(String? id) async {
    if (id != null && !appIconOptions.any((o) => o.id == id)) {
      return AppIconResult.failure('Unknown icon "$id".');
    }
    try {
      await _channel.invokeMethod<void>('setIcon', {'name': id});
      return AppIconResult.success(id);
    } on PlatformException catch (e) {
      return AppIconResult.failure(
          e.message ?? 'The system refused to change the icon.');
    } on MissingPluginException {
      return const AppIconResult.failure(
          'Changing the icon is not available on this platform.');
    }
  }
}
