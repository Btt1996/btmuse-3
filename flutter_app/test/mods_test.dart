// Phase 6 import settings: manifest, archive attacks, GitHub pin,
// Layer A apply/rollback, Layer B sandbox escapes, manage/safe mode.
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/features/addons/addon_models.dart';
import 'package:btmu/features/mods/mod_models.dart';
import 'package:btmu/features/mods/mod_package.dart';
import 'package:btmu/features/mods/mod_runtime.dart';
import 'package:btmu/features/mods/mod_store.dart';
import 'package:btmu/features/provider/provider_store.dart';

Map<String, Object?> _manifest({
  String version = '1.0.0',
  List<String> permissions = const ['ui.theme', 'ui.screens'],
  List<String> hosts = const [],
  List<Object?> modules = const [
    {'type': 'theme', 'file': 'theme.json'},
    {'type': 'screen', 'file': 'screen.json'},
  ],
  List<Object?> scripts = const [],
  String layer = 'A',
}) =>
    {
      'btmusMod': 1, 'id': 'com.example.deepsea', 'name': 'Deep Sea',
      'author': 'Example', 'version': version, 'description': 'Deeper.',
      'layer': layer, 'btmus': {'min': '4.0.0', 'max': null},
      'permissions': permissions, 'hosts': hosts,
      'modules': modules, 'scripts': scripts,
    };

List<int> _zip(Map<String, String> files, {bool symlink = false}) {
  final archive = Archive();
  for (final e in files.entries) {
    final bytes = utf8.encode(e.value);
    final file = ArchiveFile(e.key, bytes.length, bytes);
    if (symlink && e.key == 'link') { file.isSymbolicLink = true; file.mode = 0xA1FF; }
    archive.addFile(file);
  }
  return ZipEncoder().encode(archive)!;
}

Map<String, String> _themeFiles({String version = '1.0.0'}) => {
      'manifest.json': jsonEncode(_manifest(version: version)),
      'theme.json': jsonEncode({
        'pages': {
          'home': {'dominant': '#2A7CA5', 'accent': '#E0704F'}
        }
      }),
      'screen.json': jsonEncode({
        'id': 'deepsea', 'title': 'Deep Sea',
        'blocks': [
          {'type': 'hero', 'title': 'Your sea, deeper.'}
        ]
      }),
    };

void main() {
  late Directory tmp;
  late ModStore store;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('btmus_mods_');
    store = ModStore(Directory('${tmp.path}/mods'));
    seaDominantOverrides.clear();
  });
  tearDown(() async {
    seaDominantOverrides.clear();
    await tmp.delete(recursive: true);
  });

  test('manifest validation: id, permission, compat, hosts', () {
    expect(ModManifest.parse(_manifest()).name, 'Deep Sea');
    expect(() => ModManifest.parse(_manifest()..['id'] = 'Bad Id'),
        throwsA(isA<ModException>()));
    expect(
        () => ModManifest.parse(_manifest(permissions: ['root'])),
        throwsA(isA<ModException>()));
    expect(
        () => ModManifest.parse(_manifest(permissions: ['network'])),
        throwsA(isA<ModException>())); // network needs hosts
    final old = _manifest()..['btmus'] = {'min': '9.0.0'};
    expect(() => ModManifest.parse(old), throwsA(isA<ModException>()));
  });

  test('zip preview + archive attacks rejected', () {
    final preview =
        ModPackage.validateZip(_zip(_themeFiles()), source: 'deepsea.zip');
    expect(preview.manifest.id, 'com.example.deepsea');
    expect(preview.fileCount, 3);
    for (final bad in [
      {'../evil.txt': 'x'},
      {'/abs.txt': 'x'},
      {'lib/native.so': 'x'},
      {'run.exe': 'x'},
    ]) {
      expect(
          () => ModPackage.validateZip(
              _zip({..._themeFiles(), ...bad}), source: 'x.zip'),
          throwsA(isA<ModException>()),
          reason: '$bad');
    }
    expect(
        () => ModPackage.validateZip(
            _zip({..._themeFiles(), 'link': 'theme.json'}, symlink: true),
            source: 'x.zip'),
        throwsA(isA<ModException>()));
    // Duplicate paths.
    final dup = Archive()
      ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')))
      ..addFile(ArchiveFile('manifest.json', 2, utf8.encode('{}')));
    expect(
        () => ModPackage.validateZip(ZipEncoder().encode(dup)!, source: 'x'),
        throwsA(isA<ModException>()));
    // Full fork: plain refusal.
    expect(
        () => ModPackage.validateZip(
            _zip({'pubspec.yaml': 'name: btmu', 'lib/main.dart': 'void main(){}'}),
            source: 'fork.zip'),
        throwsA(predicate(
            (e) => e is ModException && e.message.contains('full Btmus fork'))));
  });

  test('GitHub parse + pinned commit fixture', () async {
    expect(ModPackage.parseGitHubUrl('https://github.com/a/b')?.repo, 'b');
    expect(ModPackage.parseGitHubUrl('https://evil.com/a/b'), isNull);
    final zip = _zip({
      for (final e in _themeFiles().entries) 'repo-abc123/${e.key}': e.value,
    });
    final preview = await ModPackage.fromGitHub(
      'https://github.com/example/deepsea',
      fetch: (url) async => url.host == 'api.github.com'
          ? utf8.encode(jsonEncode({'sha': 'abc123def456'}))
          : zip,
    );
    expect(preview.commit, 'abc123def456');
    expect(preview.manifest.name, 'Deep Sea');
  });

  test('Layer A theme+screen apply, disable, rollback, safe mode', () async {
    await store.install(
        ModPackage.validateZip(_zip(_themeFiles()), source: 'a.zip'));
    var state = await store.load();
    final runtime = ModRuntime(store);
    var result =
        await runtime.applyAll(mods: state.mods, safeMode: state.safeMode);
    expect(result.applied.join(), contains('theme:'));
    expect(seaDominantOverrides[SeaPage.home]?.dominant,
        const Color(0xFF2A7CA5));
    expect(runtime.screens.single.title, 'Deep Sea');

    // Update then rollback.
    await store.install(ModPackage.validateZip(
        _zip(_themeFiles(version: '2.0.0')), source: 'b.zip'));
    state = await store.load();
    expect(state.mods.single.manifest.version, '2.0.0');
    expect(state.mods.single.previousVersion, '1.0.0');
    await store.rollback('com.example.deepsea');
    state = await store.load();
    expect(state.mods.single.manifest.version, '1.0.0');

    // Safe mode clears overrides; disable too; remove deletes.
    await store.setSafeMode(true);
    state = await store.load();
    await runtime.applyAll(mods: state.mods, safeMode: state.safeMode);
    expect(seaDominantOverrides, isEmpty);
    await store.setSafeMode(false);
    await store.setEnabled('com.example.deepsea', false);
    state = await store.load();
    await runtime.applyAll(mods: state.mods, safeMode: false);
    expect(seaDominantOverrides, isEmpty);
    await store.remove('com.example.deepsea');
    expect((await store.load()).mods, isEmpty);
  });

  test('Layer A provider definition registers import source', () async {
    final files = {
      'manifest.json': jsonEncode(_manifest(
        permissions: ['providers.add', 'network', 'downloads'],
        hosts: ['archive.example.com'],
        modules: [
          {'type': 'provider', 'file': 'provider.json'}
        ],
      )),
      'provider.json': jsonEncode({
        'baseUrl': 'https://archive.example.com',
        'provider': {
          'btmusProvider': 1, 'id': 'archive', 'name': 'Archive',
          'mode': 'search',
          'search': {'path': '/search?q={query}&page={page}'},
          'hosts': ['archive.example.com'],
        },
      }),
    };
    await store.install(ModPackage.validateZip(_zip(files), source: 'p.zip'));
    final providers = InMemoryProviderStore();
    final runtime = ModRuntime(store, providerStore: providers);
    final state = await store.load();
    final result = await runtime.applyAll(mods: state.mods, safeMode: false);
    expect(result.applied.join(), contains('provider:Archive'));
    expect((await providers.list()).single.name, 'Archive');
  });

  // 4.2: flutter_js (the QuickJS engine) was removed. Scripted mods are
  // rejected at manifest parse with a plain reason; only declarative
  // (Layer A) mods install.
  test('scripted mods are rejected in 4.2 (no JS engine)', () {
    expect(
      () => ModManifest.parse(_manifest(
        layer: 'AB',
        modules: const [],
        scripts: [
          {'entry': 'scripts/main.js', 'hooks': ['onImport']}
        ],
      )),
      throwsA(isA<ModException>()),
    );
    expect(
      () => ModManifest.parse(_manifest(layer: 'AB', modules: const [])),
      throwsA(isA<ModException>()),
    );
    // Declarative mods still parse.
    expect(ModManifest.parse(_manifest()).layer, 'A');
  });

  test('declarative addon module installs through runtime', () async {
    final files = {
      'manifest.json': jsonEncode(_manifest(
        modules: [
          {'type': 'addon', 'file': 'addon.json'}
        ],
      )),
      'addon.json': jsonEncode({
        'btmusAddon': 1,
        'id': 'my-addon',
        'name': 'My Addon',
        'description': 'Test addon',
        'kind': 'provider',
        'fields': [
          {'key': 'link', 'label': 'Link', 'kind': 'url', 'required': true}
        ],
      }),
    };
    await store.install(ModPackage.validateZip(_zip(files), source: 'a.zip'));
    final mod = (await store.load()).mods.single;
    final saved = <AddonSpec>[];
    final runtime = ModRuntime(store, addonSaver: (spec) async {
      saved.add(spec);
    });
    final result = await runtime.applyAll(mods: [mod], safeMode: false);
    expect(result.applied.join(), contains('addon:my-addon'));
    expect(saved.map((s) => s.id), ['my-addon']);
  });

  test('crash twice auto-disables', () async {
    await store.install(
        ModPackage.validateZip(_zip(_themeFiles()), source: 'a.zip'));
    expect(await store.recordCrash('com.example.deepsea'), isFalse);
    expect(await store.recordCrash('com.example.deepsea'), isTrue);
    expect((await store.load()).mods.single.enabled, isFalse);
  });
}
