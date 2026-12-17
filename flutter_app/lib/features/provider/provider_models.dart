import 'dart:convert';

/// Btmus Provider Protocol v1 models (Phase 4). New clean feature —
/// not an X2 revival. No Spotify/SoundCloud.
enum ProviderMode { search, files, link }

extension ProviderModeName on ProviderMode {
  String get wire => name;
  static ProviderMode? fromWire(Object? v) => switch (v) {
        'search' => ProviderMode.search,
        'files' => ProviderMode.files,
        'link' => ProviderMode.link,
        _ => null,
      };
}

enum ProviderAuthType { none, token, basic }

class ProviderManifest {
  final String id;
  final String name;
  final ProviderMode mode;
  final String? searchPath;
  final String? filesPath;
  final String? resolvePath;
  final String resolveMethod;
  final Map<String, Object?>? resolveBody;
  final ProviderAuthType authType;
  final String authLabel;
  final List<String> hosts;
  final String? linkPrompt;

  const ProviderManifest({
    required this.id,
    required this.name,
    required this.mode,
    this.searchPath,
    this.filesPath,
    this.resolvePath,
    this.resolveMethod = 'POST',
    this.resolveBody,
    this.authType = ProviderAuthType.none,
    this.authLabel = 'Your token',
    this.hosts = const [],
    this.linkPrompt,
  });

  bool get needsAuth => authType != ProviderAuthType.none;

  Map<String, Object?> toJson() => {
        'btmusProvider': 1,
        'id': id,
        'name': name,
        'mode': mode.wire,
        if (searchPath != null) 'search': {'path': searchPath},
        if (filesPath != null) 'files': {'path': filesPath},
        if (resolvePath != null)
          'resolve': {
            'path': resolvePath,
            'method': resolveMethod,
            if (resolveBody != null) 'body': resolveBody,
          },
        'auth': {'type': authType.name, 'label': authLabel},
        'hosts': hosts,
        if (linkPrompt != null) 'linkPrompt': linkPrompt,
      };

  String encode() => jsonEncode(toJson());

  static ProviderManifest? tryParse(Object? raw, {required Uri base}) {
    if (raw is! Map) return null;
    if (raw['btmusProvider'] != 1) return null;
    final mode = ProviderModeName.fromWire(raw['mode']);
    if (mode == null) return null;
    String? pathOf(String key) {
      final v = raw[key];
      if (v is Map && v['path'] is String) return v['path'] as String;
      if (v is String) return v;
      return null;
    }

    final resolve = raw['resolve'];
    final auth = raw['auth'];
    final hostsRaw = raw['hosts'];
    return ProviderManifest(
      id: (raw['id'] as String?)?.trim().isNotEmpty == true
          ? raw['id'] as String
          : base.host,
      name: (raw['name'] as String?)?.trim().isNotEmpty == true
          ? raw['name'] as String
          : base.host,
      mode: mode,
      searchPath: pathOf('search') ??
          (mode == ProviderMode.search ? '/search?q={query}&page={page}' : null),
      filesPath: pathOf('files') ?? (mode == ProviderMode.files ? '/files' : null),
      resolvePath:
          pathOf('resolve') ?? (mode == ProviderMode.link ? '/resolve' : null),
      resolveMethod: resolve is Map && resolve['method'] is String
          ? (resolve['method'] as String).toUpperCase()
          : 'POST',
      resolveBody: resolve is Map && resolve['body'] is Map
          ? Map<String, Object?>.from(resolve['body'] as Map)
          : null,
      authType: switch (auth is Map ? auth['type'] : null) {
        'token' => ProviderAuthType.token,
        'basic' => ProviderAuthType.basic,
        _ => ProviderAuthType.none,
      },
      authLabel: auth is Map && auth['label'] is String
          ? auth['label'] as String
          : 'Your token',
      // Declared hosts plus the provider's own base host (the user
      // typed that link). Endpoint templates pointing elsewhere do
      // NOT gain credential access (Phase 7).
      hosts: {
        base.host.toLowerCase(),
        if (hostsRaw is List)
          ...hostsRaw.whereType<String>().map((h) => h.toLowerCase()),
      }.toList(),
      linkPrompt: raw['linkPrompt'] as String? ??
          (raw['prompt'] as String?),
    );
  }

  static ProviderManifest? tryDecode(String encoded, {required Uri base}) {
    try {
      return tryParse(jsonDecode(encoded), base: base);
    } catch (_) {
      return null;
    }
  }
}

class ProviderItem {
  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationSeconds;
  final String format;
  final Uri downloadUrl;
  final Uri? artworkUrl;
  final int? sizeBytes;

  const ProviderItem({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSeconds = 0,
    this.format = 'mp3',
    required this.downloadUrl,
    this.artworkUrl,
    this.sizeBytes,
  });

  String get extension {
    final f = format.toLowerCase().replaceAll('.', '');
    if (f.isNotEmpty && f.length <= 5) return f;
    final seg = downloadUrl.pathSegments.isEmpty
        ? ''
        : downloadUrl.pathSegments.last;
    final dot = seg.lastIndexOf('.');
    return dot > 0 ? seg.substring(dot + 1).toLowerCase() : 'mp3';
  }
}

class ProviderItemPage {
  final List<ProviderItem> items;
  final String? nextPage;
  final int skippedUnsafe;
  const ProviderItemPage(this.items, {this.nextPage, this.skippedUnsafe = 0});
}

/// A connected provider: stays in Btmus as an extension + history.
class ConnectedProvider {
  final String id; // manifest id + base host, stable row key
  final String name;
  final Uri baseUrl;
  final ProviderManifest manifest;
  final bool enabled;
  final int createdAtMs;
  final int lastUsedAtMs;

  const ConnectedProvider({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.manifest,
    this.enabled = true,
    required this.createdAtMs,
    required this.lastUsedAtMs,
  });

  ProviderMode get mode => manifest.mode;

  ConnectedProvider copyWith({
    String? name,
    ProviderManifest? manifest,
    bool? enabled,
    int? lastUsedAtMs,
  }) =>
      ConnectedProvider(
        id: id,
        name: name ?? this.name,
        baseUrl: baseUrl,
        manifest: manifest ?? this.manifest,
        enabled: enabled ?? this.enabled,
        createdAtMs: createdAtMs,
        lastUsedAtMs: lastUsedAtMs ?? this.lastUsedAtMs,
      );

  Map<String, Object?> toRow() => {
        'id': id,
        'name': name,
        'base_url': baseUrl.toString(),
        'mode': mode.wire,
        'manifest_json': manifest.encode(),
        'enabled': enabled ? 1 : 0,
        'created_at_ms': createdAtMs,
        'last_used_at_ms': lastUsedAtMs,
      };

  static ConnectedProvider? fromRow(Map<String, Object?> row) {
    final base = Uri.tryParse(row['base_url'] as String? ?? '');
    if (base == null) return null;
    final manifest =
        ProviderManifest.tryDecode(row['manifest_json'] as String? ?? '', base: base);
    if (manifest == null) return null;
    return ConnectedProvider(
      id: row['id'] as String,
      name: row['name'] as String? ?? manifest.name,
      baseUrl: base,
      manifest: manifest,
      enabled: (row['enabled'] as int? ?? 1) == 1,
      createdAtMs: row['created_at_ms'] as int? ?? 0,
      lastUsedAtMs: row['last_used_at_ms'] as int? ?? 0,
    );
  }
}

/// Result of probing a provider link.
sealed class ProviderProbe {
  const ProviderProbe();
}

/// Detected cleanly. [initialItems] set for direct-files mode.
class ProviderDetected extends ProviderProbe {
  final ProviderManifest manifest;
  final Uri baseUrl;
  final ProviderItemPage? initialItems;
  const ProviderDetected(this.manifest, this.baseUrl, {this.initialItems});
}

/// Manifest declares auth and no credential is stored yet.
class ProviderNeedsAuth extends ProviderProbe {
  final ProviderManifest manifest;
  final Uri baseUrl;
  const ProviderNeedsAuth(this.manifest, this.baseUrl);
}

/// Bounded inspection could not classify: user confirms the mode.
class ProviderAmbiguous extends ProviderProbe {
  final Uri baseUrl;
  final String found;
  const ProviderAmbiguous(this.baseUrl, this.found);
}

class ProviderException implements Exception {
  final String message;
  const ProviderException(this.message);
  @override
  String toString() => message;
}

/// Download host outside manifest hosts + base host: ask user once.
class ProviderHostConfirmation extends ProviderException {
  final String host;
  ProviderHostConfirmation(this.host)
      : super('This file comes from $host, which the provider did '
            'not declare. Allow it?');
}
