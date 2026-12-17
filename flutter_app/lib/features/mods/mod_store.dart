import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'mod_models.dart';
import 'mod_package.dart';

/// File-based mod registry: documents/mods/<id>/<version>/ + registry
/// JSON. Update keeps previous version for one-tap rollback. Safe
/// mode disables all mods; core + library never depend on a mod.
class ModStore {
  ModStore(this.root);
  final Directory root;

  static Future<ModStore> open() async {
    final docs = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(docs.path, 'mods'));
    await root.create(recursive: true);
    return ModStore(root);
  }

  File get _registry => File(p.join(root.path, 'registry.json'));
  Directory modDir(String id, String version) =>
      Directory(p.join(root.path, id, version));

  Future<({List<InstalledMod> mods, bool safeMode})> load() async {
    if (!await _registry.exists()) return (mods: <InstalledMod>[], safeMode: false);
    try {
      final raw = jsonDecode(await _registry.readAsString());
      if (raw is! Map) return (mods: <InstalledMod>[], safeMode: false);
      final mods = <InstalledMod>[];
      for (final m in (raw['mods'] as List? ?? const [])) {
        try {
          mods.add(InstalledMod.fromJson(Map<String, Object?>.from(m as Map)));
        } catch (_) {
          // A broken registry entry never breaks the app.
        }
      }
      return (mods: mods, safeMode: raw['safeMode'] == true);
    } catch (_) {
      return (mods: <InstalledMod>[], safeMode: false);
    }
  }

  Future<void> _save(List<InstalledMod> mods, bool safeMode) async {
    await root.create(recursive: true);
    final tmp = File('${_registry.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'safeMode': safeMode,
      'mods': mods.map((m) => m.toJson()).toList(),
    }));
    await tmp.rename(_registry.path);
  }

  Future<List<InstalledMod>> install(ModPreview preview) async {
    final state = await load();
    final manifest = preview.manifest;
    final dir = modDir(manifest.id, manifest.version);
    if (await dir.exists()) await dir.delete(recursive: true);
    await dir.create(recursive: true);
    for (final entry in preview.files.entries) {
      final out = File(p.join(dir.path, entry.key));
      // Paths were validated in ModPackage; double-check containment.
      if (!p.isWithin(dir.path, out.path)) {
        throw ModException('Unsafe path: ${entry.key}');
      }
      await out.parent.create(recursive: true);
      await out.writeAsBytes(entry.value, flush: true);
    }
    final existing =
        state.mods.where((m) => m.id == manifest.id).firstOrNull;
    final installed = InstalledMod(
      manifest: manifest, enabled: true, source: preview.source,
      commit: preview.commit,
      installedAtMs: DateTime.now().millisecondsSinceEpoch,
      previousVersion:
          existing != null && existing.manifest.version != manifest.version
              ? existing.manifest.version
              : existing?.previousVersion,
      fileHashes: ModPackage.hashes(preview.files),
    );
    final mods = [
      for (final m in state.mods) if (m.id != manifest.id) m,
      installed,
    ];
    await _save(mods, state.safeMode);
    return mods;
  }

  Future<List<InstalledMod>> setEnabled(String id, bool enabled) async {
    final state = await load();
    final mods = [
      for (final m in state.mods)
        m.id == id ? m.copyWith(enabled: enabled, crashCount: enabled ? 0 : m.crashCount) : m,
    ];
    await _save(mods, state.safeMode);
    return mods;
  }

  Future<void> setSafeMode(bool on) async {
    final state = await load();
    await _save(state.mods, on);
  }

  /// One-tap rollback to the kept previous version.
  Future<List<InstalledMod>> rollback(String id) async {
    final state = await load();
    final mod = state.mods.where((m) => m.id == id).firstOrNull;
    final prev = mod?.previousVersion;
    if (mod == null || prev == null) {
      throw const ModException('No previous version kept for this mod.');
    }
    final dir = modDir(id, prev);
    final manifestFile = File(p.join(dir.path, 'manifest.json'));
    if (!await manifestFile.exists()) {
      throw const ModException('Previous version files are gone.');
    }
    final manifest = ModManifest.decode(await manifestFile.readAsBytes());
    final rolled = InstalledMod(
      manifest: manifest, enabled: true, source: mod.source,
      commit: mod.commit, installedAtMs: mod.installedAtMs,
      previousVersion: mod.manifest.version, fileHashes: mod.fileHashes,
    );
    final mods = [for (final m in state.mods) if (m.id != id) m, rolled];
    await _save(mods, state.safeMode);
    return mods;
  }

  Future<List<InstalledMod>> remove(String id) async {
    final state = await load();
    final dir = Directory(p.join(root.path, id));
    if (await dir.exists()) await dir.delete(recursive: true);
    final mods = state.mods.where((m) => m.id != id).toList();
    await _save(mods, state.safeMode);
    return mods;
  }

  /// A mod that crashes twice auto-disables with notice.
  Future<bool> recordCrash(String id) async {
    final state = await load();
    var autoDisabled = false;
    final mods = <InstalledMod>[];
    for (final m in state.mods) {
      if (m.id != id) {
        mods.add(m);
        continue;
      }
      final crashes = m.crashCount + 1;
      autoDisabled = crashes >= 2;
      mods.add(m.copyWith(
          crashCount: crashes, enabled: autoDisabled ? false : m.enabled));
    }
    await _save(mods, state.safeMode);
    return autoDisabled;
  }

  Future<String?> readModFile(InstalledMod mod, String relative) async {
    final file = File(p.join(modDir(mod.id, mod.manifest.version).path, relative));
    if (!p.isWithin(modDir(mod.id, mod.manifest.version).path, file.path)) {
      return null;
    }
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  // Isolated per-mod storage namespace. Never other mods, never tokens.
  File _storageFile(String id) => File(p.join(root.path, id, 'storage.json'));

  Future<Map<String, Object?>> storageRead(String id) async {
    final f = _storageFile(id);
    if (!await f.exists()) return {};
    try {
      final raw = jsonDecode(await f.readAsString());
      return raw is Map ? Map<String, Object?>.from(raw) : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> storageWrite(String id, Map<String, Object?> values) async {
    final f = _storageFile(id);
    await f.parent.create(recursive: true);
    if (jsonEncode(values).length > 256 * 1024) {
      throw const ModException('Mod storage quota exceeded (256KB).');
    }
    await f.writeAsString(jsonEncode(values));
  }
}
