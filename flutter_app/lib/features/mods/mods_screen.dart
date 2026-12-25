import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/app_providers.dart';
import '../provider/provider_store.dart';
import 'mod_models.dart';
import 'mod_package.dart';
import 'mod_runtime.dart';
import 'mod_store.dart';

final modStoreProvider = FutureProvider<ModStore>((ref) => ModStore.open());

/// Settings → Import settings (Phase 6): GitHub repo or zip with
/// major modifications. Preview permissions before install, manage
/// mods, safe mode. Declarative (Layer A) modules only in 4.2 — the
/// scripted JS layer was removed.
class ModsScreen extends ConsumerStatefulWidget {
  const ModsScreen({super.key, this.storeOverride});
  final ModStore? storeOverride;
  @override
  ConsumerState<ModsScreen> createState() => _ModsScreenState();
}

class _ModsScreenState extends ConsumerState<ModsScreen> {
  final _urlController = TextEditingController();
  ModStore? _store;
  List<InstalledMod> _mods = const [];
  bool _safeMode = false;
  bool _busy = false;
  String? _message;
  ModPreview? _preview;
  ModRuntime? _runtime;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _store = widget.storeOverride ?? await ModStore.open();
    _runtime = ModRuntime(_store!,
        providerStore: widget.storeOverride == null
            ? SqfliteProviderStore(ref.read(localDatabaseProvider))
            : null);
    await _reload();
  }

  Future<void> _reload() async {
    final state = await _store!.load();
    final result = await _runtime!
        .applyAll(mods: state.mods, safeMode: state.safeMode);
    if (!mounted) return;
    setState(() {
      _mods = state.mods;
      _safeMode = state.safeMode;
      if (result.notes.isNotEmpty) _message = result.notes.join('\n');
    });
  }

  Future<void> _guard(Future<void> Function() fn) async {
    setState(() { _busy = true; _message = null; });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _message = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fromGitHub() => _guard(() async {
        final preview = await ModPackage.fromGitHub(_urlController.text);
        setState(() => _preview = preview);
      });

  Future<void> _fromZip() => _guard(() async {
        final picked = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['zip', 'btmusmod'],
          withData: true,
        );
        final file = picked?.files.firstOrNull;
        if (file == null) return;
        final bytes = file.bytes ??
            (file.path == null ? null : await File(file.path!).readAsBytes());
        if (bytes == null) throw const ModException('Could not read that file.');
        setState(() => _preview =
            ModPackage.validateZip(bytes, source: file.name));
      });

  Future<void> _install() => _guard(() async {
        await _store!.install(_preview!);
        setState(() {
          _message = 'Installed "${_preview!.manifest.name}".';
          _preview = null;
        });
        await _reload();
      });

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Import settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 140),
        children: [
          const Text(
            'Major modifications, like a custom update: a full UI redesign '
            '(palette, shape and density), new sea colours, new import '
            'addons, new screens. Paste a GitHub repo or pick a zip. You '
            'see exactly what it changes and what it can access before '
            'anything installs.',
            style: TextStyle(color: Color(0xA8FAF9F5), height: 1.45),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _urlController,
            decoration: const InputDecoration(
              hintText: 'github.com/owner/repo',
              prefixIcon: Icon(Icons.link_rounded),
            ),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: FilledButton(
                onPressed: _busy ? null : _fromGitHub,
                child: const Text('Preview GitHub'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: _busy ? null : _fromZip,
                child: const Text('Pick zip file'),
              ),
            ),
          ]),
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (_message != null) ...[
            const SizedBox(height: 16),
            Text(_message!,
                style: const TextStyle(color: Color(0xFFE9AC94), height: 1.4)),
          ],
          if (preview != null) ...[
            const SizedBox(height: 22),
            _PreviewCard(preview: preview, onInstall: _busy ? null : _install,
                onCancel: () => setState(() => _preview = null)),
          ],
          const SizedBox(height: 26),
          Row(children: [
            const Expanded(
              child: Text('Installed modifications',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            const Text('Safe mode'),
            Switch(
              value: _safeMode,
              onChanged: (v) => _guard(() async {
                await _store!.setSafeMode(v);
                await _reload();
              }),
            ),
          ]),
          const Text(
            'Safe mode disables every mod. Your library and player '
            'never depend on a mod.',
            style: TextStyle(color: Color(0x99FAF9F5), fontSize: 13),
          ),
          const SizedBox(height: 14),
          if (_mods.isEmpty)
            const Text('No modifications yet.',
                style: TextStyle(color: Color(0x99FAF9F5))),
          for (final mod in _mods)
            _ModTile(
              mod: mod,
              dimmed: _safeMode,
              onToggle: (v) => _guard(() async {
                await _store!.setEnabled(mod.id, v);
                await _reload();
              }),
              onRollback: mod.previousVersion == null
                  ? null
                  : () => _guard(() async {
                        await _store!.rollback(mod.id);
                        await _reload();
                      }),
              onRemove: () => _guard(() async {
                await _store!.remove(mod.id);
                await _reload();
              }),
            ),
          if (_runtime != null && _runtime!.screens.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text('Mod screens',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            for (final screen in _runtime!.screens)
              ListTile(
                title: Text(screen.title),
                subtitle: Text('from ${screen.modId}'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => ModCustomScreen(def: screen))),
              ),
          ],
          const SizedBox(height: 26),
          const Text(
            'Honest boundary: mods run inside Btmus through its '
            'extension API (declarative modules only, declared hosts only, '
            'no tokens or arbitrary files). Scripted mods are not '
            'supported in Btmus 4.2 — the JavaScript engine was removed. '
            'A full Btmus fork is a new app and needs its own IPA/APK '
            'install.',
            style: TextStyle(color: Color(0x80FAF9F5), fontSize: 12.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.preview, required this.onInstall, required this.onCancel});
  final ModPreview preview;
  final VoidCallback? onInstall;
  final VoidCallback onCancel;
  @override
  Widget build(BuildContext context) {
    final m = preview.manifest;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0x2EFAF9F5),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0x2EFAF9F5)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(m.name,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text('by ${m.author} · v${m.version} · ${preview.source}'
            '${preview.commit == null ? '' : ' @ ${preview.commit!.substring(0, 7)}'}',
            style: const TextStyle(color: Color(0xA8FAF9F5))),
        if (m.description.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(m.description, style: const TextStyle(height: 1.4)),
        ],
        const SizedBox(height: 12),
        Text('Changes: ${[
          for (final mod in m.modules) mod.type,
        ].join(', ')}'),
        const SizedBox(height: 6),
        Text('Permissions: ${m.permissions.isEmpty ? 'none' : m.permissions.join(', ')}'),
        if (m.hosts.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Network hosts: ${m.hosts.join(', ')}'),
        ],
        const SizedBox(height: 6),
        Text('${preview.fileCount} files · '
            '${(preview.totalBytes / 1024).toStringAsFixed(0)} KB'),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(
            child: FilledButton(
                onPressed: onInstall, child: const Text('Install mod')),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton(
                onPressed: onCancel, child: const Text('Cancel')),
          ),
        ]),
      ]),
    );
  }
}

class _ModTile extends StatelessWidget {
  const _ModTile({
    required this.mod, required this.dimmed, required this.onToggle,
    required this.onRollback, required this.onRemove,
  });
  final InstalledMod mod;
  final bool dimmed;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onRollback;
  final VoidCallback onRemove;
  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: dimmed ? 0.45 : 1,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('${mod.manifest.name}  v${mod.manifest.version}'),
        subtitle: Text(
            '${mod.manifest.author} · ${mod.source}'
            '${mod.previousVersion == null ? '' : ' · rollback to v${mod.previousVersion}'}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          if (onRollback != null)
            IconButton(
                icon: const Icon(Icons.history_rounded),
                tooltip: 'Rollback',
                onPressed: onRollback),
          IconButton(
              icon: const Icon(Icons.delete_outline_rounded),
              tooltip: 'Remove',
              onPressed: onRemove),
          Switch(value: mod.enabled, onChanged: onToggle),
        ]),
      ),
    );
  }
}

/// Renders a mod's declarative screen from built-in blocks only.
class ModCustomScreen extends StatelessWidget {
  const ModCustomScreen({super.key, required this.def});
  final ModScreenDef def;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
          backgroundColor: Colors.transparent, elevation: 0, title: Text(def.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 120),
        children: [
          for (final block in def.blocks)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: switch (block['type']) {
                'hero' => Text('${block['title'] ?? ''}',
                    style: const TextStyle(
                        fontSize: 34, fontWeight: FontWeight.w700, height: 1.05)),
                'button' => FilledButton(
                    onPressed: () {},
                    child: Text('${block['label'] ?? 'Open'}')),
                'search' => TextField(
                    decoration: InputDecoration(
                        hintText: '${block['hint'] ?? 'Search'}',
                        prefixIcon: const Icon(Icons.search_rounded))),
                _ => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${block['title'] ?? block['text'] ?? ''}'),
                    subtitle: block['subtitle'] == null
                        ? null
                        : Text('${block['subtitle']}'),
                  ),
              },
            ),
        ],
      ),
    );
  }
}
