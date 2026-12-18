import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app/sea/living_sea.dart';
import '../../app/sharbon/sharbon_engine.dart';
import '../../app/sharbon/sharbon_overlay.dart' show sharbonModSettings;
import '../../core/networking/safe_url.dart';
import '../provider/provider_models.dart';
import '../provider/provider_store.dart';
import 'mod_models.dart';
import 'mod_script.dart';
import 'mod_store.dart';

/// A declarative screen composed from built-in blocks (Layer A) or
/// registered by a script (Layer B). Actions come from a fixed
/// vocabulary — mods never inject arbitrary widgets/code into UI.
class ModScreenDef {
  const ModScreenDef(
      {required this.id,
      required this.title,
      required this.blocks,
      required this.modId});
  final String id, title, modId;
  final List<Map<String, Object?>> blocks;
}

class ModApplyResult {
  const ModApplyResult({required this.applied, required this.notes});
  final List<String> applied;
  final List<String> notes;
}

/// Applies enabled mods (Layer A) and runs script hooks (Layer B)
/// with failure isolation: a broken mod is noted/auto-disabled,
/// core and library keep working.
class ModRuntime {
  ModRuntime(this.store, {this.providerStore});
  final ModStore store;
  final ProviderStore? providerStore;

  final List<ModScreenDef> screens = [];
  final Map<String, String> strings = {};
  final List<String> registeredProviders = [];

  static Color? parseColor(Object? raw) {
    if (raw is! String) return null;
    final hex = raw.replaceAll('#', '');
    if (hex.length == 6) {
      final v = int.tryParse(hex, radix: 16);
      return v == null ? null : Color(0xFF000000 | v);
    }
    if (hex.length == 8) {
      final v = int.tryParse(hex, radix: 16);
      return v == null ? null : Color(v);
    }
    return null;
  }

  /// Contrast guard: sea dominants must stay readable with ivory
  /// text (logo/text opposite background). Too-bright dominants
  /// are rejected with explanation, not applied.
  static bool readableOnSea(Color c) {
    final lum = c.computeLuminance();
    return lum < 0.55;
  }

  Future<ModApplyResult> applyAll({
    required List<InstalledMod> mods,
    required bool safeMode,
  }) async {
    screens.clear();
    strings.clear();
    // Charbon mod settings reset every apply: disabling/removing the
    // mod (or safe mode) returns Sharbon to built-in defaults.
    sharbonModSettings.value = SharbonModSettings.defaults;
    registeredProviders.clear();
    seaDominantOverrides.clear();
    final applied = <String>[];
    final notes = <String>[];
    // Mod-registered providers live only while their mod is enabled:
    // prune rows from disabled/removed mods and in safe mode, so a
    // disabled mod never leaves a live import source behind.
    if (providerStore != null) {
      final enabledIds = safeMode
          ? const <String>{}
          : mods.where((m) => m.enabled).map((m) => m.id).toSet();
      for (final row in await providerStore!.list()) {
        if (!row.id.startsWith('mod:')) continue;
        final owner = row.id.split(':').elementAtOrNull(1);
        if (owner == null || !enabledIds.contains(owner)) {
          await providerStore!.remove(row.id);
        }
      }
    }
    if (safeMode) {
      notes.add('Safe mode: all mods disabled.');
      return ModApplyResult(applied: applied, notes: notes);
    }
    for (final mod in mods.where((m) => m.enabled)) {
      try {
        await _applyMod(mod, applied, notes);
      } catch (e) {
        final auto = await store.recordCrash(mod.id);
        notes.add(
            'Mod "${mod.manifest.name}" failed: $e${auto ? ' Auto-disabled after repeated crashes.' : ''}');
      }
    }
    return ModApplyResult(applied: applied, notes: notes);
  }

  Future<void> _applyMod(
      InstalledMod mod, List<String> applied, List<String> notes) async {
    for (final module in mod.manifest.modules) {
      final text = await store.readModFile(mod, module.file);
      if (text == null) throw ModException('Missing ${module.file}');
      final data = jsonDecode(text);
      if (data is! Map) throw ModException('${module.file} is not an object.');
      final map = Map<String, Object?>.from(data);
      switch (module.type) {
        case 'theme' || 'sea':
          if (!mod.manifest.permissions.contains('ui.theme')) {
            throw const ModException(
                'Theme module without ui.theme permission.');
          }
          final pages = map['pages'] is Map ? map['pages'] as Map : const {};
          var count = 0;
          for (final entry in pages.entries) {
            final page =
                SeaPage.values.where((p) => p.name == entry.key).firstOrNull;
            if (page == null || entry.value is! Map) continue;
            final spec = entry.value as Map;
            final dominant = parseColor(spec['dominant']);
            final accent = parseColor(spec['accent']);
            if (dominant == null) continue;
            if (!readableOnSea(dominant)) {
              notes.add(
                  'Theme "${mod.manifest.name}": ${entry.key} dominant too bright for ivory text — skipped.');
              continue;
            }
            seaDominantOverrides[page] = SeaDominant(
              dominant: dominant,
              accent: accent ?? seaDominants[page]!.accent,
            );
            count++;
          }
          applied.add('theme:${mod.id} ($count pages)');
        case 'provider' || 'source':
          if (!mod.manifest.permissions.contains('providers.add')) {
            throw const ModException(
                'Provider module without providers.add permission.');
          }
          final base = Uri.tryParse('${map['baseUrl'] ?? ''}');
          if (base == null || base.host.isEmpty) {
            throw const ModException('Provider module needs baseUrl.');
          }
          try {
            SafeUrl.validate(base);
          } on SafeUrlException catch (e) {
            throw ModException('Provider baseUrl refused: ${e.message}');
          }
          final manifest =
              ProviderManifest.tryParse(map['provider'] ?? map, base: base);
          if (manifest == null) {
            throw const ModException(
                'Provider module is not a Btmus provider manifest.');
          }
          if (providerStore != null) {
            final id = 'mod:${mod.id}:${manifest.id}';
            final existing = (await providerStore!.list())
                .where((r) => r.id == id)
                .firstOrNull;
            final now = DateTime.now().millisecondsSinceEpoch;
            await providerStore!.upsert(ConnectedProvider(
              id: id,
              name: manifest.name, baseUrl: base, manifest: manifest,
              // Re-applying must not resurrect a provider the user
              // disabled, nor reset its history timestamps.
              enabled: existing?.enabled ?? true,
              createdAtMs: existing?.createdAtMs ?? now,
              lastUsedAtMs: existing?.lastUsedAtMs ?? now,
            ));
          }
          registeredProviders.add(manifest.name);
          applied.add('provider:${manifest.name}');
        case 'screen':
          if (!mod.manifest.permissions.contains('ui.screens')) {
            throw const ModException(
                'Screen module without ui.screens permission.');
          }
          final blocks = (map['blocks'] as List? ?? const [])
              .whereType<Map>()
              .map((b) => Map<String, Object?>.from(b))
              .where((b) => const {
                    'hero',
                    'list',
                    'row',
                    'button',
                    'search',
                    'text'
                  }.contains(b['type']))
              .toList();
          screens.add(ModScreenDef(
            id: '${map['id'] ?? module.file}',
            title: '${map['title'] ?? mod.manifest.name}',
            blocks: blocks,
            modId: mod.id,
          ));
          applied.add('screen:${map['title'] ?? mod.id}');
        case 'strings':
          if (!mod.manifest.permissions.contains('ui.screens')) {
            throw const ModException(
                'Strings module without ui.screens permission.');
          }
          for (final e in map.entries) {
            if (e.value is String) strings[e.key] = e.value as String;
          }
          applied.add('strings:${mod.id}');
        case 'charbon':
          if (!mod.manifest.permissions.contains('ui.charbon')) {
            throw const ModException(
                'Charbon module without ui.charbon permission.');
          }
          sharbonModSettings.value = parseCharbonSettings(map);
          applied.add('charbon:${mod.id}');
        case 'font':
          notes.add('Font module "${mod.manifest.name}" recorded; '
              'custom font loading uses Settings font import.');
          applied.add('font:${mod.id}');
      }
    }
  }

  /// Validates/clamps a declarative charbon module:
  /// {"sizeScale":1.2,"playFrequency":2,"weights":{"roll":5},
  ///  "animations":["hang","peek","roll"]}
  /// Unknown animation names are dropped, numbers clamped, never
  /// throws on shape — a bad field falls back to its default.
  static SharbonModSettings parseCharbonSettings(Map<String, Object?> map) {
    double num_(Object? v, double fallback, double lo, double hi) =>
        v is num ? v.toDouble().clamp(lo, hi) : fallback;
    final weights = <String, int>{};
    if (map['weights'] is Map) {
      for (final e in (map['weights'] as Map).entries) {
        if (SharbonModSettings.knownAnimations.contains(e.key) &&
            e.value is num) {
          weights['${e.key}'] = (e.value as num).round().clamp(0, 20);
        }
      }
    }
    Set<String>? animations;
    if (map['animations'] is List) {
      animations = (map['animations'] as List)
          .whereType<String>()
          .where(SharbonModSettings.knownAnimations.contains)
          .toSet();
    }
    return SharbonModSettings(
      sizeScale: num_(map['sizeScale'], 1, 0.6, 1.6),
      playFrequency: num_(map['playFrequency'], 1, 0.25, 4),
      weights: weights,
      animations: animations,
    );
  }

  /// Runs one Layer B hook with isolation + intent execution.
  Future<ModScriptResult> runHook({
    required InstalledMod mod,
    required String hook,
    required Map<String, Object?> input,
    required List<Map<String, Object?>> librarySnapshot,
    Future<void> Function(Uri, Map<String, Object?>)? onDownload,
    bool forceMini = false,
  }) async {
    final script =
        mod.manifest.scripts.where((s) => s.hooks.contains(hook)).firstOrNull;
    if (script == null) throw ModException('Mod has no "$hook" hook.');
    final source = await store.readModFile(mod, script.entry);
    if (source == null) throw ModException('Script missing: ${script.entry}');
    final storage = await store.storageRead(mod.id);
    final host = ModHost(
      manifest: mod.manifest,
      librarySnapshot: librarySnapshot,
      storage: storage,
      onDownload: onDownload,
    );
    try {
      final result = await ModScriptEngine.run(
        source: source,
        hook: hook,
        input: input,
        host: host,
        forceMini: forceMini,
      );
      await host.executeIntents(result.intents);
      if (mod.manifest.permissions.contains('storage')) {
        await store.storageWrite(mod.id, storage);
      }
      return result;
    } catch (e) {
      await store.recordCrash(mod.id);
      rethrow;
    }
  }
}
