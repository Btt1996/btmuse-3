// Btmus 4.2 (Ahmed item 7): cover check can use a CUSTOM SOURCE set in
// Settings. The user supplies one or more source templates, e.g.
//
//   https://my-covers.example.com/{artist}/{album}.jpg
//   https://my-covers.example.com/{title}.jpg
//
// Placeholders (URL-encoded for you):
//   {title} {artist} {album}
//
// Every fetch goes through the same SafeFetcher (SSRF guard + size cap)
// and the same image validation as the built-in sources (magic bytes,
// dimension cap), so a custom source can never bypass safety.
//
// The result is one candidate per template with a fixed score of 70: a
// custom source is the user's own choice, so it ranks below an exact
// built-in match but above a weak guess. When a template has no
// {placeholder}, the URL is fetched as-is (a single chosen cover).
import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/networking/safe_url.dart';
import 'cover_sources.dart';

const String _prefsKey = 'btmu_custom_cover_sources_v1';

/// A custom cover source as the user typed it.
class CustomCoverSourceConfig {
  const CustomCoverSourceConfig({
    required this.name,
    required this.urlTemplate,
    this.score = 70,
  });

  final String name;
  final String urlTemplate;
  final int score;

  Map<String, Object?> toJson() => {
        'name': name,
        'url': urlTemplate,
        'score': score,
      };

  static CustomCoverSourceConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = raw['url'];
    if (url is! String || url.trim().isEmpty) return null;
    final name = raw['name'] is String && (raw['name'] as String).trim().isNotEmpty
        ? (raw['name'] as String).trim()
        : Uri.tryParse(url)?.host ?? 'Custom source';
    return CustomCoverSourceConfig(
      name: name,
      urlTemplate: url.trim(),
      score: raw['score'] is num ? (raw['score'] as num).toInt().clamp(1, 99) : 70,
    );
  }

  /// Validates the template's static prefix: scheme must be http(s) and
  /// SafeUrl must accept the host (no localhost / private IPs).
  String? validate() {
    final probe = urlTemplate
        .replaceAll('{title}', 'x')
        .replaceAll('{artist}', 'x')
        .replaceAll('{album}', 'x');
    final uri = Uri.tryParse(probe);
    if (uri == null || !(uri.isScheme('http') || uri.isScheme('https'))) {
      return 'The URL must start with http:// or https://';
    }
    if (uri.host.isEmpty) return 'The URL needs a host name.';
    try {
      SafeUrl.validate(uri);
    } on SafeUrlException catch (e) {
      return e.message;
    }
    return null;
  }

  bool get hasPlaceholder =>
      urlTemplate.contains('{title}') ||
      urlTemplate.contains('{artist}') ||
      urlTemplate.contains('{album}');

  Uri? resolve(CoverQuery q) {
    final url = urlTemplate
        .replaceAll('{title}', Uri.encodeComponent(q.title))
        .replaceAll('{artist}', Uri.encodeComponent(q.artist))
        .replaceAll('{album}', Uri.encodeComponent(q.album));
    return Uri.tryParse(url);
  }
}

/// Persists the custom cover sources (SharedPreferences JSON list, not
/// secrets — plain preferences).
abstract final class CustomCoverSourceStore {
  static Future<List<CustomCoverSourceConfig>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (CustomCoverSourceConfig.fromJson(e) != null)
            CustomCoverSourceConfig.fromJson(e)!,
      ];
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(List<CustomCoverSourceConfig> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _prefsKey, jsonEncode(list.map((e) => e.toJson()).toList()));
  }
}

/// A [CoverSource] backed by a user template.
class CustomCoverSource implements CoverSource {
  CustomCoverSource(this.config, {CoverFetcher? fetch, SafeFetcher? fetcher})
      : _fetch = resolveCoverFetch(fetcher: fetcher, fetch: fetch);

  final CustomCoverSourceConfig config;
  final CoverFetcher _fetch;

  @override
  String get name => config.name;

  @override
  Future<List<CoverCandidate>> search(CoverQuery query) async {
    final uri = config.resolve(query);
    if (uri == null) return const [];
    try {
      SafeUrl.validate(uri);
    } on SafeUrlException {
      return const [];
    }
    // Probe: the candidate URL is only shown once it really serves an
    // image; a template without placeholders returns as-is for download.
    final bytes = await _probe(uri);
    if (!config.hasPlaceholder && bytes == null) return const [];
    return [
      CoverCandidate(
        title: query.title,
        artist: query.artist,
        album: query.album,
        durationSeconds: query.durationSeconds,
        coverUrl: uri.toString(),
        source: 'custom:${config.name}',
        score: config.score,
      ),
    ];
  }

  Future<Uint8List?> _probe(Uri uri) async {
    try {
      final res = await _fetch(uri,
          headers: const {
            'User-Agent': coverUserAgent,
            'Accept': 'image/jpeg,image/png',
          },
          maxBytes: coverMaxBytes);
      final bytes = Uint8List.fromList(res.bytes);
      // Same magic-byte validation as the built-in download path.
      if (bytes.length > coverMaxBytes) return null;
      final mime = CoverSearchService.validateImageBytes(bytes);
      if (mime == null) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
