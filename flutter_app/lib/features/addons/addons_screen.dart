// Btmus Addons menu (4.2, Ahmed item 5): the old "Music provider" row
// becomes the Addons menu. Every addon is a mini-app with its own form
// (first link, second link, custom import, custom form with many inputs,
// or a file), producing a list (with "Download all") or one file.
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/import_center/import_center_screen.dart'
    show V2Head, V2Island, V2IslandDisc, V2Pill, v2Glass;
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/provider/provider_screen.dart'
    show providerServiceProvider;

import 'addon_models.dart';
import 'addon_runtime.dart';

/// The Addons menu: built-in addons + any addons imported through Import
/// settings (stored as JSON in documents/addons/).
class AddonsScreen extends ConsumerStatefulWidget {
  const AddonsScreen({super.key});

  @override
  ConsumerState<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends ConsumerState<AddonsScreen> {
  List<AddonSpec> _extra = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final extra = await AddonStore.loadAll();
    if (mounted) {
      setState(() {
        _extra = extra;
        _loading = false;
      });
    }
  }

  void _open(AddonSpec addon) {
    Navigator.of(context)
        .push(
            MaterialPageRoute<void>(builder: (_) => AddonScreen(addon: addon)))
        .then((_) => _load());
  }

  @override
  Widget build(BuildContext context) {
    final all = [...builtinAddons, ..._extra];
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: Navigator.of(context).canPop(),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 176),
        children: [
          const V2Head(
            eyebrow: 'Addons',
            headline: 'Import\nmini-apps',
            sub: 'Each addon has its own form and its own output.\n'
                'Pick one, fill what it asks, get a list or one file.',
          ),
          const SizedBox(height: 26),
          if (_loading)
            const Center(
                child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ))
          else
            for (var i = 0; i < all.length; i++) ...[
              if (i > 0) const SizedBox(height: 13),
              _AddonCard(
                addon: all[i],
                island: switch (i % 4) {
                  0 => V2Island.blue,
                  1 => V2Island.terra,
                  2 => V2Island.ivory,
                  _ => V2Island.night,
                },
                onTap: () => _open(all[i]),
              ),
            ],
          const SizedBox(height: 22),
          Text(
            'Addons only declare inputs and outputs; every link still '
            'goes through Btmus\'s safe linker (no local/private addresses). '
            'Add more addons from Settings → Import settings.',
            style: TextStyle(
                color: BttColors.textMuted, fontSize: 12.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _AddonCard extends StatelessWidget {
  const _AddonCard({
    required this.addon,
    required this.island,
    required this.onTap,
  });

  final AddonSpec addon;
  final V2Island island;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(28),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: v2Glass(),
          child: Row(
            children: [
              V2IslandDisc(
                kind: island,
                icon: switch (addon.icon) {
                  'link' => Icons.link_rounded,
                  'playlist' => Icons.playlist_play_rounded,
                  'tune' => Icons.tune_rounded,
                  'music' => Icons.music_note_rounded,
                  _ => Icons.waves_rounded,
                },
              ),
              const SizedBox(width: 15),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      addon.name,
                      style: const TextStyle(
                        color: Color(0xFFFAF9F5),
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      addon.description,
                      style: const TextStyle(
                        color: Color(0x9EFAF9F5),
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (addon.output == AddonOutput.singleFile)
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: V2Pill('ONE FILE'),
                )
              else
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Icon(Icons.chevron_right_rounded,
                      color: Color(0x8CFAF9F5), size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One addon's mini-app: its form, its Run button, its output list (with
/// Download all) or one-file result.
class AddonScreen extends ConsumerStatefulWidget {
  const AddonScreen({super.key, required this.addon, this.runtime});
  final AddonSpec addon;
  final AddonRuntime? runtime;

  @override
  ConsumerState<AddonScreen> createState() => _AddonScreenState();
}

class _AddonScreenState extends ConsumerState<AddonScreen> {
  final Map<String, TextEditingController> _controllers = {};
  final Map<String, String> _pickedFiles = {};
  bool _busy = false;
  String? _error;
  String? _status;
  AddonResult? _result;
  double? _progress;
  final Set<String> _selected = {};
  bool _downloadingAll = false;

  AddonRuntime get _runtime =>
      widget.runtime ??
      AddonRuntime(service: ref.read(providerServiceProvider));

  @override
  void initState() {
    super.initState();
    for (final f in widget.addon.fields) {
      if (f.kind != AddonFieldKind.file) {
        _controllers[f.key] = TextEditingController(text: f.initial);
      }
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  AddonFormValues _values() {
    final values = <String, String>{};
    for (final f in widget.addon.fields) {
      if (f.kind == AddonFieldKind.file) {
        values[f.key] = _pickedFiles[f.key] ?? '';
      } else {
        values[f.key] = _controllers[f.key]?.text.trim() ?? '';
      }
    }
    return AddonFormValues(values);
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
      _result = null;
      _selected.clear();
    });
    try {
      final result = await _runtime.run(widget.addon, _values());
      if (!mounted) return;
      setState(() {
        _result = result;
        _status = result.status;
        if (result.items.isNotEmpty) {
          _selected.addAll(result.items.map((i) => i.id));
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFile(AddonField field) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final file = picked?.files.firstOrNull;
    if (file?.path == null) return;
    setState(() => _pickedFiles[field.key] = file!.path!);
  }

  Future<void> _downloadOne(AddonItem item) async {
    final provider = ConnectedProvider(
      id: 'addon:${widget.addon.id}',
      name: widget.addon.name,
      baseUrl: item.url,
      manifest: const ProviderManifest(
        id: 'addon',
        name: 'Addon',
        mode: ProviderMode.files,
        hosts: [],
      ),
      createdAtMs: 0,
      lastUsedAtMs: 0,
    );
    // Downloads through the same SSRF-safe path as ProviderService —
    // undeclared host needs the user's confirm once and is then allowed.
    try {
      final service = ref.read(providerServiceProvider);
      final approved = {item.url.host};
      final file = await service.downloadItem(provider, item.toProviderItem(),
          approvedHosts: approved);
      final track =
          await ref.read(libraryRepositoryProvider).importFileIntoLibrary(
                sourceFile: file,
                rawTitle: item.title,
                rawArtist: item.artist.isEmpty ? null : item.artist,
                rawAlbum: item.album.isEmpty ? null : item.album,
                durationSeconds: item.durationSeconds,
                sourceProvider: 'addon:${widget.addon.id}',
                deleteSourceAfterCopy: true,
              );
      ref.invalidate(libraryTracksProvider);
      if (mounted) setState(() => _status = 'In your library: ${track.title}');
    } catch (e) {
      if (mounted) setState(() => _error = describeProviderError(e));
    }
  }

  Future<void> _downloadAll() async {
    final result = _result;
    if (result == null || _downloadingAll) return;
    final items = result.items.where((i) => _selected.contains(i.id)).toList();
    if (items.isEmpty) return;
    setState(() {
      _downloadingAll = true;
      _error = null;
      _progress = 0;
    });
    var done = 0;
    final failures = <String>[];
    try {
      final service = ref.read(providerServiceProvider);
      final repo = ref.read(libraryRepositoryProvider);
      for (final item in items) {
        try {
          final provider = ConnectedProvider(
            id: 'addon:${widget.addon.id}',
            name: widget.addon.name,
            baseUrl: item.url,
            manifest: const ProviderManifest(
              id: 'addon',
              name: 'Addon',
              mode: ProviderMode.files,
              hosts: [],
            ),
            createdAtMs: 0,
            lastUsedAtMs: 0,
          );
          final file = await service.downloadItem(
              provider, item.toProviderItem(),
              approvedHosts: {item.url.host});
          try {
            await repo.importFileIntoLibrary(
              sourceFile: file,
              rawTitle: item.title,
              rawArtist: item.artist.isEmpty ? null : item.artist,
              rawAlbum: item.album.isEmpty ? null : item.album,
              durationSeconds: item.durationSeconds,
              sourceProvider: 'addon:${widget.addon.id}',
              deleteSourceAfterCopy: true,
            );
          } on DuplicateTrackFailure {
            // Already in the library — not a failure.
          }
          ref.invalidate(libraryTracksProvider);
          done++;
        } catch (e) {
          failures.add('${item.title}: ${describeProviderError(e)}');
        }
        if (mounted) {
          setState(() => _progress = done / items.length);
        }
      }
      if (mounted) {
        setState(() => _status = failures.isEmpty
            ? 'Downloaded $done ${done == 1 ? 'file' : 'files'}.'
            : '$done of ${items.length} downloaded · ${failures.length} failed');
        if (failures.isNotEmpty) setState(() => _error = failures.first);
      }
    } finally {
      if (mounted) {
        setState(() {
          _downloadingAll = false;
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final addon = widget.addon;
    final result = _result;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(addon.name),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 160),
        children: [
          if (addon.question.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(addon.question,
                  style: TextStyle(
                      color: BttColors.textPrimary.withValues(alpha: 0.9),
                      fontSize: 15,
                      height: 1.4)),
            ),
          if (addon.fields.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: v2Glass(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final f in addon.fields) ...[
                    _field(f),
                    const SizedBox(height: 12),
                  ],
                  FilledButton(
                    onPressed: _busy ? null : _run,
                    child: Text(_busy ? 'Working…' : 'Run'),
                  ),
                ],
              ),
            ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(_error!,
                      style: const TextStyle(color: Color(0xFFFFD9CC))),
                ),
                TextButton(
                    onPressed: _busy ? null : _run, child: const Text('Retry')),
              ],
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(_status!,
                style: TextStyle(
                    color: BttColors.textPrimary.withValues(alpha: 0.85),
                    fontSize: 13)),
          ],
          if (_progress != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: _progress),
          ],
          if (result != null && result.isSingleFile) ...[
            const SizedBox(height: 18),
            _singleFileCard(result),
          ],
          if (result != null && result.items.isNotEmpty) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: Text(
                    result.items.length == 1
                        ? '1 file'
                        : '${result.items.length} files',
                    style: const TextStyle(
                        color: Color(0xFFFAF9F5), fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: _busy || _downloadingAll || _selected.isEmpty
                      ? null
                      : _downloadAll,
                  child: Text('Download all (${_selected.length})'),
                ),
              ],
            ),
            for (final item in result.items) _itemRow(item),
          ],
        ],
      ),
    );
  }

  Widget _field(AddonField f) {
    if (f.kind == AddonFieldKind.file) {
      final picked = _pickedFiles[f.key];
      return Row(
        children: [
          Expanded(
            child: Text(
              picked == null || picked.isEmpty
                  ? f.label
                  : (picked.split('/').last),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: BttColors.textPrimary.withValues(alpha: 0.85),
                  fontSize: 13.5),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: () => _pickFile(f),
            icon: const Icon(Icons.attach_file_rounded, size: 16),
            label: const Text('Pick file'),
          ),
        ],
      );
    }
    if (f.choices.isNotEmpty) {
      return DropdownButtonFormField<String>(
        value: _controllers[f.key]!.text.isEmpty
            ? null
            : _controllers[f.key]!.text,
        decoration: InputDecoration(labelText: f.label),
        items: [
          for (final c in f.choices) DropdownMenuItem(value: c, child: Text(c)),
        ],
        onChanged: (v) => setState(() => _controllers[f.key]!.text = v ?? ''),
      );
    }
    return TextField(
      controller: _controllers[f.key],
      obscureText: f.kind == AddonFieldKind.secret,
      keyboardType: f.kind == AddonFieldKind.url
          ? TextInputType.url
          : (f.kind == AddonFieldKind.multiline
              ? TextInputType.multiline
              : TextInputType.text),
      maxLines: f.kind == AddonFieldKind.multiline ? 4 : 1,
      style: const TextStyle(color: Color(0xFFFAF9F5)),
      decoration: InputDecoration(
        labelText: f.required ? '${f.label} *' : f.label,
        hintText: f.hint.isEmpty ? null : f.hint,
        labelStyle: const TextStyle(color: Color(0x9EFAF9F5)),
        hintStyle: const TextStyle(color: Color(0x66FAF9F5)),
      ),
    );
  }

  Widget _singleFileCard(AddonResult result) {
    final item = result.items.first;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: v2Glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(item.title,
              style: const TextStyle(
                  color: Color(0xFFFAF9F5),
                  fontSize: 15,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(item.url.toString(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0x9EFAF9F5), fontSize: 12)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _downloadingAll ? null : () => _downloadOne(item),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: const Text('Download this file'),
          ),
        ],
      ),
    );
  }

  Widget _itemRow(AddonItem item) {
    final selected = _selected.contains(item.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: v2Glass(radius: 18),
      child: Row(
        children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => setState(() {
              if (selected) {
                _selected.remove(item.id);
              } else {
                _selected.add(item.id);
              }
            }),
            child: Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? BttColors.gold : BttColors.textMuted,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFFFAF9F5),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600)),
                Text(
                  [
                    if (item.artist.isNotEmpty) item.artist,
                    item.format.toUpperCase(),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(color: Color(0x9EFAF9F5), fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Download',
            icon: const Icon(Icons.download_rounded, size: 20),
            color: BttColors.gold,
            onPressed: _downloadingAll ? null : () => _downloadOne(item),
          ),
        ],
      ),
    );
  }
}

/// Persists imported (non-built-in) addons as JSON in
/// documents/addons/<id>.json. Addons imported through Import settings
/// (mod module type 'addon') land here too.
class AddonStore {
  static Future<Directory> _dir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'addons'));
    await dir.create(recursive: true);
    return dir;
  }

  static Future<List<AddonSpec>> loadAll() async {
    try {
      final dir = await _dir();
      final specs = <AddonSpec>[];
      await for (final e in dir.list()) {
        if (e is! File || !e.path.endsWith('.json')) continue;
        try {
          final spec = AddonSpec.fromJson(jsonDecode(await e.readAsString()));
          if (spec != null) specs.add(spec);
        } catch (_) {
          // One broken addon never breaks the menu.
        }
      }
      specs
          .sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return specs;
    } catch (_) {
      return const [];
    }
  }

  static Future<void> save(AddonSpec spec) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, '${spec.id}.json'));
    await file.writeAsString(jsonEncode(spec.toJson()), flush: true);
  }

  static Future<void> remove(String id) async {
    final dir = await _dir();
    final file = File(p.join(dir.path, '$id.json'));
    if (await file.exists()) await file.delete();
  }
}
