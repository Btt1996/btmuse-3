// Addon runtime (4.2, item 5): turns an AddonSpec + collected form values
// into an output — a LIST of importable items, or ONE file — using only
// the existing, SSRF-guarded services (ProviderService + M3uParser).
//
// Nothing new goes on the wire: an addon is a *shape* over ProviderService
// / M3uParser. That is why there is no arbitrary code here and no new
// network surface.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/networking/safe_url.dart';
import '../playlist_import/m3u_parser.dart';
import '../provider/provider_models.dart';
import '../provider/provider_service.dart';
import 'addon_models.dart';

/// One row in an addon's output list.
class AddonItem {
  const AddonItem({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationSeconds = 0,
    this.format = 'mp3',
    required this.url,
    this.sizeBytes,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationSeconds;
  final String format;
  final Uri url;
  final int? sizeBytes;

  ProviderItem toProviderItem() => ProviderItem(
        id: id,
        title: title,
        artist: artist,
        album: album,
        durationSeconds: durationSeconds,
        format: format,
        downloadUrl: url,
        sizeBytes: sizeBytes,
      );
}

class AddonResult {
  const AddonResult({
    required this.addon,
    this.items = const [],
    this.singleFileUrl,
    this.status = '',
  });

  final AddonSpec addon;
  final List<AddonItem> items;

  /// Set for [AddonOutput.singleFile].
  final Uri? singleFileUrl;
  final String status;

  bool get isSingleFile => singleFileUrl != null;
  bool get isEmpty => items.isEmpty && singleFileUrl == null;
}

/// Resolves an addon's form values to a list or a single file URL.
///
/// [readTextFile] is injectable so tests can feed a playlist file without
/// touching the filesystem.
class AddonRuntime {
  AddonRuntime({
    ProviderService? service,
    SafeFetcher? fetcher,
    Future<String> Function(String path)? readTextFile,
  })  : _service = service ?? ProviderService(),
        _fetcher = fetcher ?? SafeFetcher(),
        _readText = readTextFile ??
            ((path) => File(path).readAsString());

  final ProviderService _service;
  final SafeFetcher _fetcher;
  final Future<String> Function(String path) _readText;

  /// Runs [addon] with [values] and returns its output.
  Future<AddonResult> run(AddonSpec addon, AddonFormValues values) async {
    final problem = values.validate(addon);
    if (problem != null) {
      throw AddonException(problem);
    }
    switch (addon.kind) {
      case AddonKind.provider:
        return _runProvider(addon, values);
      case AddonKind.m3u:
        return _runM3u(addon, values);
      case AddonKind.direct:
        return _runDirect(addon, values);
    }
  }

  Future<AddonResult> _runProvider(
      AddonSpec addon, AddonFormValues values) async {
    final base = _service.normalizeLink(values.link);
    final credential = values.token.isEmpty ? null : values.token;
    final probe = await _service.probe(base, credential: credential);
    final (ProviderManifest manifest, ProviderItemPage? initial) =
        switch (probe) {
      ProviderDetected() => (probe.manifest, probe.initialItems),
      ProviderNeedsAuth() => throw const AddonException(
          'This provider asks for a token. Add it in the Token field.'),
      ProviderAmbiguous() => throw AddonException(probe.found),
    };

    ProviderItemPage page;
    if (values.secondLink.isNotEmpty) {
      // Second-link addons: the playlist/share URL is resolved through the
      // provider's resolve endpoint (exactly like the Provider screen).
      final provider = ConnectedProvider(
        id: '${manifest.id}@${base.host}',
        name: manifest.name,
        baseUrl: base,
        manifest: manifest,
        createdAtMs: 0,
        lastUsedAtMs: 0,
      );
      page = await _service.resolveLink(provider, values.secondLink,
          credential: credential);
    } else if (values.query.isNotEmpty &&
        manifest.mode == ProviderMode.search) {
      final provider = ConnectedProvider(
        id: '${manifest.id}@${base.host}',
        name: manifest.name,
        baseUrl: base,
        manifest: manifest,
        createdAtMs: 0,
        lastUsedAtMs: 0,
      );
      page = await _service.search(provider, values.query,
          credential: credential);
    } else if (initial != null) {
      page = initial;
    } else {
      final provider = ConnectedProvider(
        id: '${manifest.id}@${base.host}',
        name: manifest.name,
        baseUrl: base,
        manifest: manifest,
        createdAtMs: 0,
        lastUsedAtMs: 0,
      );
      page = await _service.files(provider, credential: credential);
    }
    return _fromPage(addon, page);
  }

  Future<AddonResult> _runM3u(AddonSpec addon, AddonFormValues values) async {
    String? text;
    Uri? baseUri;
    final filePath = (values.values['file'] ?? '').trim();
    if (filePath.isNotEmpty) {
      text = await _readText(filePath);
    } else if (values.link.isNotEmpty) {
      final uri = Uri.tryParse(
          values.link.contains('://') ? values.link : 'https://${values.link}');
      if (uri == null) throw const AddonException('That is not a valid link.');
      final fetched = await _fetcher.fetch(
        SafeUrl.validate(uri),
        maxBytes: 4 * 1024 * 1024,
        timeout: const Duration(seconds: 20),
        headers: const {'Accept': '*/*'},
        authHeaders: const {},
        authHosts: const {},
      );
      text = utf8.decode(fetched.bytes, allowMalformed: true);
      baseUri = fetched.finalUrl;
    }
    if (text == null || text.trim().isEmpty) {
      throw const AddonException('Pick a playlist file or paste a link.');
    }
    final parsed = M3uParser.parse(text, baseUrl: baseUri);
    final items = <AddonItem>[];
    var skipped = 0;
    for (final e in parsed.entries) {
      try {
        SafeUrl.validate(e.url);
      } on SafeUrlException {
        skipped++;
        continue;
      }
      final seg = e.url.pathSegments.isEmpty ? '' : e.url.pathSegments.last;
      final dot = seg.lastIndexOf('.');
      final fmt = dot > 0 ? seg.substring(dot + 1).toLowerCase() : 'mp3';
      items.add(AddonItem(
        id: e.url.toString(),
        title: e.title.trim().isEmpty ? 'Track ${items.length + 1}' : e.title,
        durationSeconds: e.durationSeconds ?? 0,
        format: fmt.length <= 5 ? fmt : 'mp3',
        url: e.url,
      ));
    }
    return AddonResult(
      addon: addon,
      items: items,
      status: [
        '${items.length} ${items.length == 1 ? 'entry' : 'entries'}',
        if (skipped > 0) '$skipped unsafe link(s) skipped',
      ].join(' · '),
    );
  }

  Future<AddonResult> _runDirect(
      AddonSpec addon, AddonFormValues values) async {
    final raw = values.link.contains('://') ? values.link : 'https://${values.link}';
    final uri = Uri.tryParse(raw);
    if (uri == null) throw const AddonException('That is not a valid link.');
    final safe = SafeUrl.validate(uri);
    final seg = safe.pathSegments.isEmpty ? '' : safe.pathSegments.last;
    final dot = seg.lastIndexOf('.');
    final fmt = dot > 0 ? seg.substring(dot + 1).toLowerCase() : 'mp3';
    return AddonResult(
      addon: addon,
      singleFileUrl: safe,
      items: [
        AddonItem(
          id: safe.toString(),
          title: dot > 0 ? seg.substring(0, dot) : (seg.isEmpty ? 'File' : seg),
          format: fmt.length <= 5 ? fmt : 'mp3',
          url: safe,
        ),
      ],
      status: 'One file ready.',
    );
  }

  AddonResult _fromPage(AddonSpec addon, ProviderItemPage page) {
    final items = [
      for (final it in page.items)
        AddonItem(
          id: it.id,
          title: it.title,
          artist: it.artist,
          album: it.album,
          durationSeconds: it.durationSeconds,
          format: it.format,
          url: it.downloadUrl,
          sizeBytes: it.sizeBytes,
        ),
    ];
    return AddonResult(
      addon: addon,
      items: items,
      status: [
        items.length == 1 ? '1 file' : '${items.length} files',
        if (page.skippedUnsafe > 0)
          '${page.skippedUnsafe} unsafe link(s) skipped',
      ].join(' · '),
    );
  }
}

class AddonException implements Exception {
  const AddonException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Writes a single-file addon result's link to a local record so the
/// caller can import it (used by the screen for "Download").
Future<File> addonTempTarget(String fileName) async {
  final dir = await getTemporaryDirectory();
  final safe = fileName.replaceAll(RegExp(r'[^A-Za-z0-9 _.-]'), '');
  return File(p.join(dir.path, 'btmus_addon_${DateTime.now().microsecondsSinceEpoch}_${safe.isEmpty ? 'file' : safe}'));
}
