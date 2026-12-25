import 'package:flutter/services.dart';

/// Actions the app can take from a `bttmu://` deep link (Siri intents).
///
/// Pure Dart: parsing is unit-tested in `test/deep_link_test.dart`. The
/// side effects (navigation, playback, import) live in
/// `DeepLinkBootstrap` (`lib/app/app.dart`), never here.
sealed class BttDeepLinkAction {
  const BttDeepLinkAction();
}

/// Siri: start playback. [shuffle] shuffles the library queue first.
class SiriPlayDeepLink extends BttDeepLinkAction {
  final bool shuffle;
  const SiriPlayDeepLink({this.shuffle = false});
}

/// Siri: play the playlist named [playlistName] (matched case-insensitively
/// against the library; no match is reported, never faked).
class SiriPlaylistDeepLink extends BttDeepLinkAction {
  final String playlistName;
  const SiriPlaylistDeepLink(this.playlistName);
}

/// Unparseable, or a link this build does not handle. Callers ignore it.
class UnknownDeepLink extends BttDeepLinkAction {
  const UnknownDeepLink();
}

/// Parses a raw link string into the action the app should take.
///
/// Accepted shapes:
///   - `bttmu://siri/play` / `bttmu://siri/shuffle` — Siri intents.
///   - `bttmu://siri/playlist?name=<name>` — Siri playlist intent.
/// Anything else is [UnknownDeepLink].
BttDeepLinkAction parseBttDeepLink(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const UnknownDeepLink();
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return const UnknownDeepLink();

  if (uri.scheme != 'bttmu') return const UnknownDeepLink();

  switch (uri.host) {
    case 'siri':
      switch (uri.path) {
        case '/play':
          return const SiriPlayDeepLink(shuffle: false);
        case '/shuffle':
          return const SiriPlayDeepLink(shuffle: true);
        case '/playlist':
          final name = uri.queryParameters['name'];
          if (name == null || name.trim().isEmpty) {
            return const UnknownDeepLink();
          }
          return SiriPlaylistDeepLink(name.trim());
        default:
          return const UnknownDeepLink();
      }
    default:
      return const UnknownDeepLink();
  }
}

/// Method-channel bridge to the native side (`AppDelegate.swift` on
/// iOS, `MainActivity.kt` on Android — implemented there in 3.2; before
/// that the channel simply did not exist on Android and every call
/// threw `MissingPluginException`).
///
/// Channel `btmu/native_bridge`:
///   - Dart → native `getInitialLink`: the link that cold-launched the
///     app, if any (captured from launch options).
///   - Dart → native `openExternalUrl {url}`: opens an http(s) URL in the
///     system browser / Telegram (used by the bot-link import to hand a
///     prefilled message to the bot).
///   - Native → Dart `onLink <raw>`: a link that arrived while the app
///     was running (Siri intent URL).
class BttNativeBridge {
  static const MethodChannel _channel = MethodChannel('btmu/native_bridge');

  final void Function(String rawLink)? onLink;

  BttNativeBridge({this.onLink}) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') {
        final raw = call.arguments as String?;
        if (raw != null && raw.isNotEmpty) onLink?.call(raw);
      }
      return null;
    });
  }

  Future<String?> getInitialLink() async {
    try {
      return await _channel.invokeMethod<String>('getInitialLink');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      // A build whose native side has no bridge (Android before 3.2):
      // no initial link, never an uncaught throw at startup.
      // MissingPluginException is NOT a PlatformException.
      return null;
    }
  }

  /// Opens [url] outside the app. Throws [NativeBridgeUnavailable]
  /// when this build has no bridge at all, and lets a native
  /// [PlatformException] (bad URL, no app can open it) through with
  /// its own code, so callers can say which step failed instead of
  /// showing a raw plugin exception.
  Future<void> openExternalUrl(String url) async {
    try {
      await _channel.invokeMethod<void>('openExternalUrl', {'url': url});
    } on MissingPluginException {
      throw const NativeBridgeUnavailable();
    }
  }

  /// 4.2 (Share Extension): absolute paths of audio files shared from
  /// other apps, copied into the App Group inbox by ShareExtension.
  /// Empty on platforms/builds without the extension (or no bridge).
  Future<List<String>> sharedInboxPaths() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>(
          'sharedInboxPaths');
      if (raw == null) return const [];
      return raw.whereType<String>().toList();
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Removes every file still in the App Group inbox (after successful
  /// import, or on explicit user clear).
  Future<int> clearSharedInbox() async {
    try {
      return await _channel.invokeMethod<int>('clearSharedInbox') ?? 0;
    } on PlatformException {
      return 0;
    } on MissingPluginException {
      return 0;
    }
  }
}

/// This build's native side does not implement `btmu/native_bridge`.
/// Should not happen from 3.2 on (both platforms implement it); kept
/// so a missing bridge is a clear sentence, not a raw
/// `MissingPluginException` on screen.
class NativeBridgeUnavailable implements Exception {
  const NativeBridgeUnavailable();

  @override
  String toString() =>
      'This build cannot open links in other apps (native bridge missing).';
}
