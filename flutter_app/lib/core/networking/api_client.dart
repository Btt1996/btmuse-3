import 'package:dio/dio.dart';

import '../../app/platform_copy.dart';

/// The app's one HTTP client (Telegram Bot API, playlist-match
/// metadata). 3.2 removed the X2 backend, Piped/Invidious instances
/// and every provider key, so this class no longer carries a backend
/// URL, an auth token or instance lists — there is no server to
/// configure and nothing to invent a URL for.
class ApiClient {
  final Dio dio;

  ApiClient({Dio? customDio})
    : dio =
          customDio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 12),
              headers: {
                // Platform-derived (3.2): an Android build never
                // claims to be iOS, and the version is current.
                'User-Agent': PlatformCopy.current.userAgent,
                'Accept': 'application/json',
              },
            ),
          );

  /// True only for public http(s) URLs: no localhost, no private or
  /// link-local ranges, no `.local` / `.internal` names. Kept from
  /// the pre-3.2 client — playlist-match validates pasted links with
  /// it before any request is made.
  static bool isSafeExternalUrl(String rawUrl) {
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed == null) return false;
    if (parsed.scheme != 'http' && parsed.scheme != 'https') return false;
    final host = parsed.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host == '0.0.0.0' ||
        host == '::1' ||
        host.startsWith('127.') ||
        host.startsWith('10.') ||
        host.startsWith('192.168.') ||
        host.startsWith('169.254.') ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      return false;
    }
    final parts = host.split('.');
    if (parts.length == 4 && parts[0] == '172') {
      final second = int.tryParse(parts[1]) ?? -1;
      if (second >= 16 && second <= 31) return false;
    }
    return true;
  }
}
