import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:btmu/app/providers/app_providers.dart';
import 'package:btmu/app/sharbon/sharbon_signals.dart';
import 'package:btmu/core/networking/safe_url.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/features/import_center/import_center_screen.dart'
    show V2Head, V2Island, V2IslandDisc, V2Pill, v2Glass;
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/provider/provider_service.dart';
import 'package:btmu/features/provider/provider_store.dart';

final providerStoreProvider = Provider<ProviderStore>(
  (ref) => SqfliteProviderStore(ref.watch(localDatabaseProvider)),
);
final providerServiceProvider =
    Provider<ProviderService>((ref) => ProviderService());
final providerRegistryProvider = Provider<ProviderRegistry>(
  (ref) => ProviderRegistry(
    store: ref.watch(providerStoreProvider),
    service: ref.watch(providerServiceProvider),
  ),
);

typedef ProviderImporter = Future<String> Function(
    ConnectedProvider provider, ProviderItem item, File file);

/// Music provider extension (Phase 4): connect once, it stays.
/// Three modes detected automatically; history tap reconnects.
class ProviderScreen extends ConsumerStatefulWidget {
  final ProviderService? service;
  final ProviderStore? store;
  final ProviderImporter? importer;
  final List<ConnectedProvider> initialHistory;
  final ConnectedProvider? initialProvider;
  final List<ProviderItem> initialItems;

  const ProviderScreen({
    super.key,
    this.service,
    this.store,
    this.importer,
    this.initialHistory = const [],
    this.initialProvider,
    this.initialItems = const [],
  });

  @override
  ConsumerState<ProviderScreen> createState() => _ProviderScreenState();
}

class _ProviderScreenState extends ConsumerState<ProviderScreen> {
  final _link = TextEditingController();
  final _search = TextEditingController();
  final _secondLink = TextEditingController();
  final _auth = TextEditingController();

  List<ConnectedProvider> _history = [];
  ConnectedProvider? _active;
  List<ProviderItem> _items = [];
  final Set<String> _selected = {};
  final Set<String> _approvedHosts = {};
  bool _busy = false;
  void _setBusy(bool v) {
    if (_busy == v) return;
    _busy = v;
    sharbonBusyDelta(v ? 1 : -1);
  }

  String? _error;
  String? _status;
  ProviderNeedsAuth? _needsAuth;
  ProviderAmbiguous? _ambiguous;
  SafeCancelToken? _cancel;
  double? _progress;

  ProviderService get _service =>
      widget.service ?? ref.read(providerServiceProvider);
  ProviderStore get _store => widget.store ?? ref.read(providerStoreProvider);

  @override
  void initState() {
    super.initState();
    _history = widget.initialHistory;
    _active = widget.initialProvider;
    _items = widget.initialItems;
    if (widget.initialHistory.isEmpty) _loadHistory();
  }

  @override
  void dispose() {
    _setBusy(false);
    _link.dispose();
    _search.dispose();
    _secondLink.dispose();
    _auth.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final list = await _store.list();
      if (mounted) setState(() => _history = list);
    } catch (_) {
      // History unavailable (tests): connect still works.
    }
  }

  String _rowId(ProviderManifest m, Uri base) =>
      '${m.id}@${base.host}${base.hasPort ? ':${base.port}' : ''}';

  Future<void> _activate(
    ProviderManifest manifest,
    Uri base, {
    ProviderItemPage? initialItems,
    String? credential,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final existing =
        _history.where((p) => p.id == _rowId(manifest, base)).firstOrNull;
    final provider = ConnectedProvider(
      id: _rowId(manifest, base),
      name: manifest.name,
      baseUrl: base,
      manifest: manifest,
      enabled: existing?.enabled ?? true,
      createdAtMs: existing?.createdAtMs ?? now,
      lastUsedAtMs: now,
    );
    await _store.upsert(provider);
    if (credential != null) {
      await _store.setCredential(provider.id, credential);
    }
    if (!mounted) return;
    setState(() {
      _active = provider;
      _items = initialItems?.items ?? [];
      _selected.clear();
      _needsAuth = null;
      _ambiguous = null;
      _status = '${manifest.name} connected — it stays as an extension.';
    });
    await _loadHistory();
    if (manifest.mode == ProviderMode.files && initialItems == null) {
      await _loadFiles();
    }
  }

  Future<void> _connect([String? rawLink]) async {
    final raw = (rawLink ?? _link.text).trim();
    if (raw.isEmpty) return;
    setState(() {
      _setBusy(true);
      _error = null;
      _status = null;
    });
    try {
      final base = _service.normalizeLink(raw);
      // Stored credential for a returning provider, if any.
      String? credential;
      for (final p in _history) {
        if (p.baseUrl.host == base.host) {
          credential = await _store.credential(p.id);
          if (credential != null) break;
        }
      }
      final probe = await _service.probe(base, credential: credential);
      switch (probe) {
        case ProviderDetected(:final manifest, :final initialItems):
          await _activate(manifest, base,
              initialItems: initialItems, credential: credential);
        case ProviderNeedsAuth():
          if (mounted) setState(() => _needsAuth = probe);
        case ProviderAmbiguous():
          if (mounted) setState(() => _ambiguous = probe);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeProviderError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitAuth() async {
    final pending = _needsAuth;
    if (pending == null || _auth.text.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final probe =
          await _service.probe(pending.baseUrl, credential: _auth.text.trim());
      if (probe is ProviderDetected) {
        await _activate(probe.manifest, pending.baseUrl,
            initialItems: probe.initialItems, credential: _auth.text.trim());
        _auth.clear();
      } else if (mounted) {
        setState(() => _error = 'That credential was not accepted.');
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmMode(ProviderMode mode) async {
    final pending = _ambiguous;
    if (pending == null) return;
    await _activate(
        _service.confirmedManifest(pending.baseUrl, mode), pending.baseUrl);
  }

  Future<void> _runItems(Future<ProviderItemPage> Function() op) async {
    setState(() {
      _setBusy(true);
      _error = null;
    });
    try {
      final page = await op();
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _selected.clear();
        _status = page.items.isEmpty
            ? 'No files came back.'
            : '${page.items.length == 1 ? '1 file' : '${page.items.length} files'}'
                '${page.skippedUnsafe > 0 ? ' · ${page.skippedUnsafe} unsafe link(s) skipped' : ''}';
      });
      final active = _active;
      if (active != null) {
        await _store.touch(active.id, DateTime.now().millisecondsSinceEpoch);
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeProviderError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadFiles() async {
    final active = _active;
    if (active == null) return;
    await _runItems(() async =>
        _service.files(active, credential: await _store.credential(active.id)));
  }

  Future<void> _doSearch() async {
    final active = _active;
    if (active == null || _search.text.trim().isEmpty) return;
    await _runItems(() async => _service.search(active, _search.text.trim(),
        credential: await _store.credential(active.id)));
  }

  Future<void> _doResolve() async {
    final active = _active;
    if (active == null || _secondLink.text.trim().isEmpty) return;
    await _runItems(() async => _service.resolveLink(
        active, _secondLink.text.trim(),
        credential: await _store.credential(active.id)));
  }

  /// 4.2 audit: Retry re-runs whatever the last failing action was —
  /// connect (when nothing is connected yet), or the active provider's
  /// search / files / resolve depending on its mode.
  Future<void> _retryLast() async {
    final active = _active;
    if (active == null) {
      await _connect();
      return;
    }
    switch (active.mode) {
      case ProviderMode.search:
        if (_search.text.trim().isNotEmpty) {
          await _doSearch();
        } else {
          await _retryConnectActive(active);
        }
      case ProviderMode.files:
        await _loadFiles();
      case ProviderMode.link:
        if (_secondLink.text.trim().isNotEmpty) {
          await _doResolve();
        } else {
          await _retryConnectActive(active);
        }
    }
  }

  Future<void> _retryConnectActive(ConnectedProvider p) async {
    if (mounted) setState(() => _error = null);
    await _runItems(() async => _service.files(p,
        credential: await _store.credential(p.id)));
  }

  Future<String> _import(ConnectedProvider p, ProviderItem item, File f) async {
    if (widget.importer != null) return widget.importer!(p, item, f);
    final repo = ref.read(libraryRepositoryProvider);
    try {
      final track = await repo.importFileIntoLibrary(
        sourceFile: f,
        rawTitle: item.title,
        rawArtist: item.artist.isEmpty ? null : item.artist,
        rawAlbum: item.album.isEmpty ? null : item.album,
        artworkUrl: item.artworkUrl?.toString(),
        durationSeconds: item.durationSeconds,
        sourceProvider: 'provider:${p.manifest.id}',
        deleteSourceAfterCopy: true,
      );
      ref.invalidate(libraryTracksProvider);
      return 'In your library: ${track.title}';
    } on DuplicateTrackFailure catch (e) {
      return 'Already in library: ${e.existingTrack.title}';
    }
  }

  Future<void> _download(List<ProviderItem> items) async {
    final active = _active;
    if (active == null || items.isEmpty) return;
    _cancel = SafeCancelToken();
    setState(() {
      _setBusy(true);
      _error = null;
      _progress = 0;
    });
    var done = 0;
    final messages = <String>[];
    try {
      final credential = await _store.credential(active.id);
      for (final item in items) {
        if (_cancel?.isCancelled ?? false) break;
        File file;
        try {
          file = await _service.downloadItem(
            active,
            item,
            credential: credential,
            approvedHosts: _approvedHosts,
            cancelToken: _cancel,
            onProgress: (received, total) {
              if (mounted && total != null && total > 0) {
                setState(
                    () => _progress = (done + received / total) / items.length);
              }
            },
          );
        } on ProviderHostConfirmation catch (e) {
          if (!mounted) return;
          final allow = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Undeclared host'),
              content: Text(e.message),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('No')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Allow')),
              ],
            ),
          );
          if (allow != true) {
            messages.add('Skipped ${item.title} (${e.host} not allowed)');
            done++;
            continue;
          }
          _approvedHosts.add(e.host.toLowerCase());
          file = await _service.downloadItem(active, item,
              credential: credential,
              approvedHosts: _approvedHosts,
              cancelToken: _cancel);
        }
        messages.add(await _import(active, item, file));
        if (await file.exists()) await file.delete();
        done++;
        if (mounted) setState(() => _progress = done / items.length);
      }
      if (mounted) {
        setState(() => _status = messages.isEmpty
            ? 'Cancelled.'
            : messages.length == 1
                ? messages.first
                : '${messages.length} files processed. ${messages.first}');
      }
    } catch (e) {
      if (mounted) setState(() => _error = describeProviderError(e));
    } finally {
      if (mounted) {
        setState(() {
          _setBusy(false);
          _progress = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _active;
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
            eyebrow: 'Music provider',
            headline: 'A stream\nthat stays',
            sub: 'Paste a provider link and connect.\n'
                'Search, files, or a second link — detected for you.',
          ),
          const SizedBox(height: 24),
          _glassCard(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _link,
                keyboardType: TextInputType.url,
                style: const TextStyle(color: Color(0xFFFAF9F5)),
                decoration: _input('Provider link', 'https://provider.example'),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : () => _connect(),
                child: Text(_busy ? 'Connecting…' : 'Connect'),
              ),
            ],
          )),
          if (_needsAuth != null) ...[
            const SizedBox(height: 14),
            _glassCard(Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${_needsAuth!.manifest.name} asks for '
                  '${_needsAuth!.manifest.authLabel.toLowerCase()}. '
                  'Stored only in secure storage on this phone.',
                  style: _subStyle,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _auth,
                  obscureText: true,
                  style: const TextStyle(color: Color(0xFFFAF9F5)),
                  decoration: _input(_needsAuth!.manifest.authLabel, ''),
                ),
                const SizedBox(height: 10),
                FilledButton(
                  onPressed: _busy ? null : _submitAuth,
                  child: const Text('Connect with credential'),
                ),
              ],
            )),
          ],
          if (_ambiguous != null) ...[
            const SizedBox(height: 14),
            _glassCard(Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_ambiguous!.found, style: _subStyle),
                const SizedBox(height: 6),
                const Text('How should Btmus use this link?',
                    style: TextStyle(
                        color: Color(0xFFFAF9F5), fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                Wrap(spacing: 8, children: [
                  OutlinedButton(
                      onPressed: () => _confirmMode(ProviderMode.search),
                      child: const Text('Search provider')),
                  OutlinedButton(
                      onPressed: () => _confirmMode(ProviderMode.files),
                      child: const Text('File list')),
                  OutlinedButton(
                      onPressed: () => _confirmMode(ProviderMode.link),
                      child: const Text('Ask second link')),
                ]),
              ],
            )),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(_error!,
                      style: const TextStyle(color: Color(0xFFFFD9CC))),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _busy ? null : _retryLast,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(_status!, style: _subStyle),
          ],
          if (_progress != null) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress),
            TextButton(
              onPressed: () => _cancel?.cancel(),
              child: const Text('Cancel download'),
            ),
          ],
          if (active != null) ...[
            const SizedBox(height: 22),
            Row(children: [
              const V2IslandDisc(kind: V2Island.blue, icon: Icons.waves),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(active.name,
                        style: const TextStyle(
                            color: Color(0xFFFAF9F5),
                            fontSize: 18,
                            fontWeight: FontWeight.w700)),
                    Text(
                      '${active.baseUrl.host} · ${switch (active.mode) {
                        ProviderMode.search => 'search provider',
                        ProviderMode.files => 'file list',
                        ProviderMode.link => 'second-link provider',
                      }} · extension on',
                      style: _subStyle,
                    ),
                  ],
                ),
              ),
              const V2Pill('CONNECTED'),
            ]),
            const SizedBox(height: 16),
            if (active.mode == ProviderMode.search)
              _glassCard(Row(children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    style: const TextStyle(color: Color(0xFFFAF9F5)),
                    decoration: _input('Search songs', 'Title or artist'),
                    onSubmitted: (_) => _doSearch(),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                    onPressed: _busy ? null : _doSearch,
                    child: const Text('Search')),
              ])),
            if (active.mode == ProviderMode.link)
              _glassCard(Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    active.manifest.linkPrompt ??
                        'This provider asks for a second link '
                            '(for example a playlist) to download from.',
                    style: _subStyle,
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _secondLink,
                        keyboardType: TextInputType.url,
                        style: const TextStyle(color: Color(0xFFFAF9F5)),
                        decoration: _input('Second link', 'https://…/playlist'),
                        onSubmitted: (_) => _doResolve(),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                        onPressed: _busy ? null : _doResolve,
                        child: const Text('Get files')),
                  ]),
                ],
              )),
            if (active.mode == ProviderMode.files)
              OutlinedButton.icon(
                onPressed: _busy ? null : _loadFiles,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh files'),
              ),
            if (_items.isNotEmpty) ...[
              const SizedBox(height: 16),
              // 4.2 audit fix: proper singular/plural, one line, never a
              // vertical "1 file(s)" wrap in a narrow column.
              Text(
                _items.length == 1 ? '1 file' : '${_items.length} files',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Color(0xFFFAF9F5), fontWeight: FontWeight.w700),
              ),
              Wrap(alignment: WrapAlignment.end, children: [
                TextButton(
                  onPressed: _busy || _selected.isEmpty
                      ? null
                      : () => _download(_items
                          .where((i) => _selected.contains(i.id))
                          .toList()),
                  child: Text('Download selected (${_selected.length})'),
                ),
                TextButton(
                  onPressed: _busy ? null : () => _download(_items),
                  child: const Text('Download all'),
                ),
              ]),
              for (final item in _items) _itemRow(item),
            ],
          ],
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 26),
            const Text('Previous providers',
                style: TextStyle(
                    color: Color(0xFFFAF9F5),
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
                'Tap to reconnect. Connected providers stay '
                'available across Btmus.',
                style: _subStyle),
            const SizedBox(height: 12),
            for (final p in _history) _historyRow(p),
          ],
        ],
      ),
    );
  }

  static const _subStyle =
      TextStyle(color: Color(0x9EFAF9F5), fontSize: 12.5, height: 1.4);

  InputDecoration _input(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Color(0x9EFAF9F5)),
        hintStyle: const TextStyle(color: Color(0x66FAF9F5)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0x29FAF9F5)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: Color(0xFFFF9BB0)),
        ),
      );

  Widget _glassCard(Widget child) => Container(
        padding: const EdgeInsets.all(18),
        decoration: v2Glass(),
        child: child,
      );

  Widget _itemRow(ProviderItem item) {
    final selected = _selected.contains(item.id);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: v2Glass(radius: 22),
        child: Row(children: [
          Checkbox(
            value: selected,
            onChanged: (v) => setState(() =>
                v == true ? _selected.add(item.id) : _selected.remove(item.id)),
          ),
          const V2IslandDisc(
              kind: V2Island.terra, icon: Icons.music_note_rounded, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Color(0xFFFAF9F5), fontWeight: FontWeight.w700)),
                Text(
                  [
                    if (item.artist.isNotEmpty) item.artist,
                    item.format.toUpperCase(),
                    if (item.sizeBytes != null)
                      '${(item.sizeBytes! / (1024 * 1024)).toStringAsFixed(1)} MB',
                  ].join(' · '),
                  style: _subStyle,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.download_rounded, color: Color(0xFFBFE9F7)),
            tooltip: 'Download',
            onPressed: _busy ? null : () => _download([item]),
          ),
        ]),
      ),
    );
  }

  Widget _historyRow(ConnectedProvider p) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: _busy ? null : () => _connect(p.baseUrl.toString()),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: v2Glass(radius: 22),
            child: Row(children: [
              const V2IslandDisc(
                  kind: V2Island.ivory, icon: Icons.history_rounded, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name,
                        style: const TextStyle(
                            color: Color(0xFFFAF9F5),
                            fontWeight: FontWeight.w700)),
                    Text(
                        '${p.baseUrl} · ${p.mode.wire}'
                        '${p.enabled ? '' : ' · off'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _subStyle),
                  ],
                ),
              ),
              Switch(
                value: p.enabled,
                onChanged: (v) async {
                  await _store.setEnabled(p.id, v);
                  await _loadHistory();
                },
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline_rounded,
                    color: Color(0x9EFAF9F5)),
                tooltip: 'Disconnect and remove from history',
                onPressed: () async {
                  await _store.remove(p.id);
                  if (_active?.id == p.id) {
                    setState(() {
                      _active = null;
                      _items = [];
                    });
                  }
                  await _loadHistory();
                },
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
