import 'dart:convert';

/// Btmus modification packages (Phase 6, Feature 4 — Import settings).
/// Ahmed: GitHub repo or zip, major modifications like a custom update.
/// Layer A declarative + Layer B sandboxed scripts. Hard facts, once:
/// Flutter AOT cannot load new Dart/native code at runtime and App
/// Store guideline 2.5.2 bars feature-changing downloaded code in App
/// Store builds; Btmus ships GitHub/sideload where Layer B runs. A
/// full fork needs a new IPA/APK — Btmus says so, never pretends.
const kModPermissions = {
  'network',
  'library.read',
  'downloads',
  'providers.add',
  'ui.screens',
  'ui.theme',
  'storage',
  'player',
  'ui.charbon',
};
const kModModuleTypes = {
  'theme',
  'provider',
  'screen',
  'strings',
  'sea',
  'source',
  'font',
  'charbon',
  // 4.2 (item 5): an addon mini-app definition, imported through Import
  // settings and added to the Addons menu.
  'addon',
};

class ModException implements Exception {
  const ModException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ModModule {
  const ModModule({required this.type, required this.file, this.data});
  final String type;
  final String file;
  final Map<String, Object?>? data;
  Map<String, Object?> toJson() => {'type': type, 'file': file};
}

class ModScript {
  const ModScript({required this.entry, required this.hooks});
  final String entry;
  final List<String> hooks;
  Map<String, Object?> toJson() => {'entry': entry, 'hooks': hooks};
}

class ModManifest {
  const ModManifest({
    required this.id,
    required this.name,
    required this.author,
    required this.version,
    required this.description,
    required this.layer,
    required this.permissions,
    required this.hosts,
    required this.modules,
    required this.scripts,
    this.minBtmus = '4.0.0',
    this.maxBtmus,
  });
  final String id, name, author, version, description, layer;
  final List<String> permissions, hosts;
  final List<ModModule> modules;
  final List<ModScript> scripts;
  final String minBtmus;
  final String? maxBtmus;
  bool get scripted => layer == 'AB' || scripts.isNotEmpty;

  Map<String, Object?> toJson() => {
        'btmusMod': 1,
        'id': id,
        'name': name,
        'author': author,
        'version': version,
        'description': description,
        'layer': layer,
        'btmus': {'min': minBtmus, 'max': maxBtmus},
        'permissions': permissions,
        'hosts': hosts,
        'modules': modules.map((m) => m.toJson()).toList(),
        'scripts': scripts.map((s) => s.toJson()).toList(),
      };

  static int _cmpVer(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final d = (i < pa.length ? pa[i] : 0) - (i < pb.length ? pb[i] : 0);
      if (d != 0) return d;
    }
    return 0;
  }

  static ModManifest parse(Object? raw, {String appVersion = '4.0.0'}) {
    if (raw is! Map)
      throw const ModException('manifest.json is not an object.');
    if (raw['btmusMod'] != 1) {
      throw const ModException('Not a Btmus mod (btmusMod must be 1).');
    }
    String req(String k) {
      final v = raw[k];
      if (v is! String || v.trim().isEmpty) {
        throw ModException('manifest.json: "$k" is required.');
      }
      return v.trim();
    }

    final id = req('id');
    if (!RegExp(r'^[a-z0-9]+(\.[a-z0-9-]+)+$').hasMatch(id)) {
      throw const ModException(
          'Mod id must be reverse-DNS, e.g. com.example.mymod.');
    }
    final version = req('version');
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      throw const ModException('Mod version must be x.y.z.');
    }
    final compat = raw['btmus'] is Map ? raw['btmus'] as Map : const {};
    final min = compat['min'] as String? ?? '4.0.0';
    final max = compat['max'] as String?;
    if (_cmpVer(appVersion, min) < 0 ||
        (max != null && _cmpVer(appVersion, max) > 0)) {
      throw ModException(
          'This mod needs Btmus $min${max == null ? '+' : '–$max'}; you have $appVersion.');
    }
    List<String> strList(String k) =>
        raw[k] is List ? (raw[k] as List).whereType<String>().toList() : [];
    final perms = strList('permissions');
    for (final p in perms) {
      if (!kModPermissions.contains(p)) {
        throw ModException('Unknown permission "$p" — refusing install.');
      }
    }
    final hosts = strList('hosts').map((h) => h.toLowerCase()).toList();
    for (final h in hosts) {
      if (!RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$').hasMatch(h)) {
        throw ModException('Invalid declared host "$h".');
      }
    }
    if (perms.contains('network') && hosts.isEmpty) {
      throw const ModException('Network permission needs declared hosts.');
    }
    final modules = <ModModule>[];
    if (raw['modules'] is List) {
      for (final m in raw['modules'] as List) {
        if (m is! Map) throw const ModException('Bad module entry.');
        final type = m['type'] as String? ?? '';
        final file = m['file'] as String? ?? '';
        if (!kModModuleTypes.contains(type)) {
          throw ModException('Unknown module type "$type".');
        }
        if (file.isEmpty || file.startsWith('/') || file.contains('..')) {
          throw ModException('Bad module file "$file".');
        }
        modules.add(ModModule(type: type, file: file));
      }
    }
    final scripts = <ModScript>[];
    if (raw['scripts'] is List) {
      for (final s in raw['scripts'] as List) {
        if (s is! Map) throw const ModException('Bad script entry.');
        final entry = s['entry'] as String? ?? '';
        if (!entry.endsWith('.js') ||
            entry.contains('..') ||
            entry.startsWith('/')) {
          throw ModException('Bad script entry "$entry".');
        }
        scripts.add(ModScript(
          entry: entry,
          hooks: s['hooks'] is List
              ? (s['hooks'] as List).whereType<String>().toList()
              : const [],
        ));
      }
    }
    final layer = raw['layer'] as String? ?? (scripts.isEmpty ? 'A' : 'AB');
    if (layer != 'A' && layer != 'AB') {
      throw ModException('Unknown layer "$layer".');
    }
    // Btmus 4.2: scripts are gone (flutter_js removed). A package that
    // declares scripted behaviour is rejected with a plain reason rather
    // than silently installing an empty mod or pretending to run it.
    if (scripts.isNotEmpty || layer == 'AB') {
      throw const ModException(
          'Scripted mods are not supported in Btmus 4.2: the JavaScript '
          'engine was removed. Only declarative mods (Layer A: theme, '
          'provider, screen, strings, charbon, font) can be installed.');
    }
    if (modules.isEmpty && scripts.isEmpty) {
      throw const ModException('Mod changes nothing: no modules, no scripts.');
    }
    return ModManifest(
      id: id,
      name: req('name'),
      author: req('author'),
      version: version,
      description: raw['description'] as String? ?? '',
      layer: layer,
      permissions: perms,
      hosts: hosts,
      modules: modules,
      scripts: scripts,
      minBtmus: min,
      maxBtmus: max,
    );
  }

  static ModManifest decode(List<int> bytes) {
    if (bytes.length > 64 * 1024) {
      throw const ModException('manifest.json is over 64KB.');
    }
    Object? raw;
    try {
      raw = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      throw const ModException('manifest.json is not valid JSON.');
    }
    return parse(raw);
  }
}

class InstalledMod {
  const InstalledMod({
    required this.manifest,
    required this.enabled,
    required this.source,
    this.commit,
    required this.installedAtMs,
    this.previousVersion,
    this.crashCount = 0,
    this.fileHashes = const {},
  });
  final ModManifest manifest;
  final bool enabled;
  final String source; // zip filename or github url
  final String? commit;
  final int installedAtMs;
  final String? previousVersion;
  final int crashCount;
  final Map<String, String> fileHashes;
  String get id => manifest.id;
  InstalledMod copyWith(
          {bool? enabled, int? crashCount, String? previousVersion}) =>
      InstalledMod(
        manifest: manifest,
        enabled: enabled ?? this.enabled,
        source: source,
        commit: commit,
        installedAtMs: installedAtMs,
        previousVersion: previousVersion ?? this.previousVersion,
        crashCount: crashCount ?? this.crashCount,
        fileHashes: fileHashes,
      );
  Map<String, Object?> toJson() => {
        'manifest': manifest.toJson(),
        'enabled': enabled,
        'source': source,
        'commit': commit,
        'installedAtMs': installedAtMs,
        'previousVersion': previousVersion,
        'crashCount': crashCount,
        'fileHashes': fileHashes,
      };
  static InstalledMod fromJson(Map<String, Object?> j) => InstalledMod(
        manifest: ModManifest.parse(j['manifest']),
        enabled: j['enabled'] == true,
        source: j['source'] as String? ?? '',
        commit: j['commit'] as String?,
        installedAtMs: j['installedAtMs'] as int? ?? 0,
        previousVersion: j['previousVersion'] as String?,
        crashCount: j['crashCount'] as int? ?? 0,
        fileHashes: j['fileHashes'] is Map
            ? Map<String, String>.from(j['fileHashes'] as Map)
            : const {},
      );
}

/// What the user sees and confirms before anything installs.
class ModPreview {
  const ModPreview({
    required this.manifest,
    required this.source,
    this.commit,
    required this.fileCount,
    required this.totalBytes,
    required this.files, // path -> bytes, validated, not yet extracted
  });
  final ModManifest manifest;
  final String source;
  final String? commit;
  final int fileCount;
  final int totalBytes;
  final Map<String, List<int>> files;
}
