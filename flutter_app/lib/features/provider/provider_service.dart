import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';
import 'package:btmu/features/provider/provider_models.dart';

/// Btmus Provider Protocol v1 client. Every remote byte through
/// [SafeFetcher]; provider never touches DB/FS — downloads land in
/// temp and the caller imports via LibraryRepository (dedup there).
class ProviderService {
  final SafeFetcher _fetcher;
  final Future<Directory> Function() _tempDir;
  final Uri Function(Uri) _validate;

  /// [urlValidator]/fetcher seams are test-only (loopback fixtures);
  /// production always SafeUrl, LAN blocked.
  ProviderService({
    SafeFetcher? fetcher,
    Future<Directory> Function()? tempDir,
    Uri Function(Uri)? urlValidator,
  })  : _fetcher = fetcher ?? SafeFetcher(),
        _tempDir = tempDir ?? getTemporaryDirectory,
        _validate = urlValidator ?? SafeUrl.validate;

  static const int maxProbeBytes = 512 * 1024;
  static const int maxItems = 500;
  static const audioExtensions = {
    'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus',
  };

  /// Schemeless input gets https; explicit scheme kept (http allowed).
  Uri normalizeLink(String raw) {
    var text = raw.trim();
    if (text.isEmpty) {
      throw const ProviderException('Paste a music provider link first.');
    }
    if (!text.contains('://')) text = 'https://$text';
    final uri = Uri.tryParse(text);
    if (uri == null) throw const ProviderException('That is not a valid link.');
    try {
      return _validate(uri);
    } on SafeUrlException catch (e) {
      throw ProviderException(e.message);
    }
  }

  Set<String> _authHosts(ConnectedProvider? provider, Uri base) => {
        base.host.toLowerCase(),
        ...?provider?.manifest.hosts,
      };

  Map<String, String> _authHeaders(ProviderManifest m, String? credential) {
    if (credential == null || credential.isEmpty) return {};
    // Item 54: some live providers (the BT VK worker) require a
    // Bearer token on search yet declare no auth in their manifest.
    // A credential the user explicitly entered for this provider is
    // sent as Bearer even then; SafeFetcher still restricts auth
    // headers to the manifest's declared hosts + base host.
    if (!m.needsAuth) return {'Authorization': 'Bearer $credential'};
    return switch (m.authType) {
      ProviderAuthType.token => {'Authorization': 'Bearer $credential'},
      ProviderAuthType.basic => {
          'Authorization':
              'Basic ${base64Encode(utf8.encode(credential))}',
        },
      ProviderAuthType.none => {},
    };
  }

  Future<SafeFetchResult> _get(
    Uri url, {
    ProviderManifest? manifest,
    String? credential,
    int maxBytes = maxProbeBytes,
    String method = 'GET',
    List<int>? body,
  }) async {
    try {
      return await _fetcher.fetch(
        _validate(url),
        maxBytes: maxBytes,
        timeout: const Duration(seconds: 15),
        headers: const {'Accept': 'application/json, */*'},
        authHeaders:
            manifest == null ? const {} : _authHeaders(manifest, credential),
        authHosts: manifest == null
            ? const {}
            : {...manifest.hosts},
        method: method,
        body: body,
      );
    } on SafeUrlException catch (e) {
      throw ProviderException(e.message);
    }
  }

  /// Connect: bounded inspection, automatic 3-mode detection.
  /// [credential] is the stored secret for this provider, if any.
  Future<ProviderProbe> probe(Uri base, {String? credential}) async {
    final manifestUrl = base.path.endsWith('/btmus/provider.json')
        ? base
        : base.replace(
            path: '${base.path.replaceAll(RegExp(r'/+$'), '')}'
                '/btmus/provider.json',
            query: null,
          );
    // 1) Manifest?
    try {
      final r = await _get(manifestUrl);
      final manifest = ProviderManifest.tryParse(
        _tryJson(r.bytes),
        base: base,
      );
      if (manifest != null) {
        if (manifest.needsAuth &&
            (credential == null || credential.isEmpty)) {
          return ProviderNeedsAuth(manifest, base);
        }
        if (manifest.mode == ProviderMode.files) {
          final items = await _fetchItems(
            _endpoint(base, manifest.filesPath ?? '/files'),
            manifest: manifest,
            credential: credential,
          );
          return ProviderDetected(manifest, base, initialItems: items);
        }
        return ProviderDetected(manifest, base);
      }
    } on ProviderException catch (e) {
      if (!e.message.contains('HTTP 404') &&
          !e.message.contains('HTTP 403')) {
        // Network/safety failure is real; only absence falls through.
        if (!e.message.contains('HTTP')) rethrow;
      }
    }
    // 2) Manifest-less: inspect the link itself.
    final r = await _get(base);
    final body = utf8.decode(r.bytes, allowMalformed: true);
    final json = _tryJson(r.bytes);
    if (json is Map && json['needsUrl'] == true) {
      final manifest = ProviderManifest(
        id: base.host,
        name: base.host,
        mode: ProviderMode.link,
        resolvePath: base.path.isEmpty ? '/resolve' : base.path,
        linkPrompt: json['prompt'] as String?,
      );
      return ProviderDetected(manifest, base);
    }
    final items = _itemsFromBody(body, json, r.finalUrl);
    if (items != null && items.items.isNotEmpty) {
      final manifest = ProviderManifest(
        id: base.host,
        name: base.host,
        mode: ProviderMode.files,
        filesPath: base.path.isEmpty ? '/' : base.path,
      );
      return ProviderDetected(manifest, base, initialItems: items);
    }
    return ProviderAmbiguous(
      base,
      json != null
          ? 'The link answered JSON Btmus does not recognise as a '
              'provider manifest or file list.'
          : 'The link answered a page with no audio files Btmus can '
              'list directly.',
    );
  }

  /// User confirmed a mode for an ambiguous link: default endpoints.
  ProviderManifest confirmedManifest(Uri base, ProviderMode mode) =>
      ProviderManifest(
        id: base.host,
        name: base.host,
        mode: mode,
        searchPath:
            mode == ProviderMode.search ? '/search?q={query}&page={page}' : null,
        filesPath: mode == ProviderMode.files
            ? (base.path.isEmpty ? '/' : base.path)
            : null,
        resolvePath: mode == ProviderMode.link ? '/resolve' : null,
      );

  Uri _endpoint(Uri base, String pathTemplate,
      {String? query, String? page, String? url}) {
    var path = pathTemplate
        .replaceAll('{query}', Uri.encodeQueryComponent(query ?? ''))
        .replaceAll('{page}', Uri.encodeQueryComponent(page ?? '1'))
        .replaceAll('{url}', Uri.encodeQueryComponent(url ?? ''));
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Uri.parse(path);
    }
    if (!path.startsWith('/')) path = '/$path';
    final parsed = Uri.parse(path);
    return base.replace(
      path: parsed.path,
      query: parsed.hasQuery ? parsed.query : null,
    );
  }

  Object? _tryJson(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return null;
    }
  }

  ProviderItemPage? _itemsFromBody(String body, Object? json, Uri base) {
    if (json != null) return _itemsFromJson(json, base);
    if (M3uParser.isPlaylistContent(body)) {
      try {
        final parsed = M3uParser.parse(body, baseUrl: base);
        var skipped = 0;
        final items = <ProviderItem>[];
        for (final e in parsed.entries.take(maxItems)) {
          try {
            _validate(e.url);
          } catch (_) {
            skipped++;
            continue;
          }
          items.add(ProviderItem(
            id: e.url.toString(),
            title: e.title,
            downloadUrl: e.url,
            format: _extOf(e.url),
          ));
        }
        return ProviderItemPage(items, skippedUnsafe: skipped);
      } catch (_) {
        return null;
      }
    }
    // HTML index: <a href="...mp3">
    final hrefs = RegExp(r'''href\s*=\s*["']([^"']+)["']''',
            caseSensitive: false)
        .allMatches(body)
        .map((m) => m.group(1)!)
        .where((h) => audioExtensions.contains(_extOf(Uri.tryParse(h))))
        .take(maxItems);
    final items = <ProviderItem>[];
    var skipped = 0;
    for (final h in hrefs) {
      final url = base.resolve(h);
      try {
        _validate(url);
      } catch (_) {
        skipped++;
        continue;
      }
      items.add(ProviderItem(
        id: url.toString(),
        title: _titleFromUrl(url),
        downloadUrl: url,
        format: _extOf(url),
      ));
    }
    return items.isEmpty ? null : ProviderItemPage(items, skippedUnsafe: skipped);
  }

  ProviderItemPage? _itemsFromJson(Object? json, Uri base) {
    List<Object?>? list;
    String? nextPage;
    if (json is List) {
      list = json;
    } else if (json is Map && json['items'] is List) {
      list = json['items'] as List;
      nextPage = json['nextPage']?.toString();
    } else {
      return null;
    }
    final items = <ProviderItem>[];
    var skipped = 0;
    for (final raw in list.take(maxItems)) {
      if (raw is! Map) continue;
      final dl = raw['downloadUrl'] ?? raw['url'] ?? raw['file'];
      if (dl is! String || dl.isEmpty) continue;
      final url = base.resolve(dl);
      try {
        _validate(url);
      } catch (_) {
        skipped++;
        continue;
      }
      final art = raw['artworkUrl'];
      Uri? artwork;
      if (art is String && art.isNotEmpty) {
        final a = base.resolve(art);
        try {
          _validate(a);
          artwork = a;
        } catch (_) {
          artwork = null;
        }
      }
      items.add(ProviderItem(
        id: raw['id']?.toString() ?? url.toString(),
        title: (raw['title'] as String?)?.trim().isNotEmpty == true
            ? raw['title'] as String
            : _titleFromUrl(url),
        artist: raw['artist'] as String? ?? '',
        album: raw['album'] as String? ?? '',
        durationSeconds: (raw['durationSeconds'] as num?)?.toInt() ?? 0,
        format: raw['format'] as String? ?? _extOf(url),
        downloadUrl: url,
        artworkUrl: artwork,
        sizeBytes: (raw['sizeBytes'] as num?)?.toInt(),
      ));
    }
    return ProviderItemPage(items, nextPage: nextPage, skippedUnsafe: skipped);
  }

  String _extOf(Uri? url) {
    if (url == null || url.pathSegments.isEmpty) return 'mp3';
    final seg = url.pathSegments.last;
    final dot = seg.lastIndexOf('.');
    return dot > 0 ? seg.substring(dot + 1).toLowerCase() : 'mp3';
  }

  String _titleFromUrl(Uri url) {
    if (url.pathSegments.isEmpty) return 'Untitled';
    var name = Uri.decodeComponent(url.pathSegments.last);
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    return name.replaceAll(RegExp(r'[-_]+'), ' ').trim();
  }

  Future<ProviderItemPage> _fetchItems(
    Uri endpoint, {
    required ProviderManifest manifest,
    String? credential,
    String method = 'GET',
    List<int>? body,
  }) async {
    final r = await _get(
      endpoint,
      manifest: manifest,
      credential: credential,
      method: method,
      body: body,
    );
    final text = utf8.decode(r.bytes, allowMalformed: true);
    final page = _itemsFromBody(text, _tryJson(r.bytes), r.finalUrl);
    if (page == null) {
      throw const ProviderException(
          'The provider answered, but with no file list Btmus can read.');
    }
    return page;
  }

  /// Mode 1: search.
  Future<ProviderItemPage> search(
    ConnectedProvider provider,
    String query, {
    String? credential,
    String page = '1',
  }) =>
      _fetchItems(
        _endpoint(provider.baseUrl,
            provider.manifest.searchPath ?? '/search?q={query}&page={page}',
            query: query, page: page),
        manifest: provider.manifest,
        credential: credential,
      );

  /// Mode 2: direct files (refresh).
  Future<ProviderItemPage> files(
    ConnectedProvider provider, {
    String? credential,
  }) =>
      _fetchItems(
        _endpoint(provider.baseUrl, provider.manifest.filesPath ?? '/files'),
        manifest: provider.manifest,
        credential: credential,
      );

  /// Mode 3: second link -> files.
  Future<ProviderItemPage> resolveLink(
    ConnectedProvider provider,
    String secondLink, {
    String? credential,
  }) async {
    final m = provider.manifest;
    final path = m.resolvePath ?? '/resolve';
    if (m.resolveMethod == 'GET' || path.contains('{url}')) {
      return _fetchItems(
        _endpoint(provider.baseUrl, path, url: secondLink),
        manifest: m,
        credential: credential,
      );
    }
    final bodyMap = <String, Object?>{
      for (final e in (m.resolveBody ?? const {'url': '{url}'}).entries)
        e.key: e.value is String
            ? (e.value as String).replaceAll('{url}', secondLink)
            : e.value,
    };
    return _fetchItems(
      _endpoint(provider.baseUrl, path),
      manifest: m,
      credential: credential,
      method: 'POST',
      body: utf8.encode(jsonEncode(bodyMap)),
    );
  }

  /// Downloads one item to temp. Caller imports + deletes.
  /// Throws [ProviderHostConfirmation] for undeclared hosts unless
  /// [approvedHosts] contains the host (user said yes once).
  Future<File> downloadItem(
    ConnectedProvider provider,
    ProviderItem item, {
    String? credential,
    Set<String> approvedHosts = const {},
    void Function(int received, int? total)? onProgress,
    SafeCancelToken? cancelToken,
  }) async {
    final url = _validate(item.downloadUrl);
    final declared = _authHosts(provider, provider.baseUrl);
    if (!declared.contains(url.host.toLowerCase()) &&
        !approvedHosts.contains(url.host.toLowerCase())) {
      throw ProviderHostConfirmation(url.host);
    }
    final dir = await _tempDir();
    final safeName =
        item.title.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
    final out = File(p.join(
      dir.path,
      'btmus_provider_${DateTime.now().microsecondsSinceEpoch}_'
      '${safeName.isEmpty ? 'song' : safeName}.${item.extension}',
    ));
    try {
      await _fetcher.downloadToFile(
        url,
        out,
        onProgress: onProgress,
        cancelToken: cancelToken,
        authHeaders: _authHeaders(provider.manifest, credential),
        authHosts: declared,
      );
    } on SafeUrlException catch (e) {
      throw ProviderException(e.message);
    }
    return out;
  }
}
