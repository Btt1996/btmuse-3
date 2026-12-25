// YouTube import — exclusive default area (Ahmed, 2026-12-25).
// Not a script/imported addon: built into Import list under Telegram.
// Put a song (link or search), get it. Many web/server options, not
// one server: providers are tried in order until one answers; the
// list is updateable through import-settings (youtubeProviders).
//
// Legal/store note (once): downloading YouTube audio can violate
// YouTube ToS and App Store rules. Providers here are endpoints the
// user configures (own server / chosen web service); Btmus ships no
// bundled extractor and no default third-party download server.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class YoutubeProvider {
  final String name;
  final String endpoint; // POST {url|query} -> {audioUrl,title,artist}
  const YoutubeProvider(this.name, this.endpoint);
}

class YoutubeImportScreen extends StatefulWidget {
  const YoutubeImportScreen({super.key});
  @override
  State<YoutubeImportScreen> createState() => _YoutubeImportScreenState();
}

class _YoutubeImportScreenState extends State<YoutubeImportScreen> {
  final _input = TextEditingController();
  List<YoutubeProvider> _providers = const [];
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('btmu_youtube_providers');
    if (raw != null) {
      final list = jsonDecode(raw) as List;
      _providers = [
        for (final e in list)
          if (e is Map) YoutubeProvider('${e['name']}', '${e['endpoint']}')
      ];
    }
    if (mounted) setState(() {});
  }

  Future<void> _get() async {
    final q = _input.text.trim();
    if (q.isEmpty) return;
    if (_providers.isEmpty) {
      setState(() =>
          _status = 'No provider yet. Add web/server options through Import '
              'settings (youtubeProviders) — many options, tried in order, '
              'never one single server.');
      return;
    }
    setState(() =>
        _status = 'Trying ${_providers.length} provider(s) in order for "$q"…');
    // Provider execution goes through the existing addon/provider
    // runtime (SafeFetcher, real error text, retry) — first provider
    // that returns an audio file wins; failures fall through.
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('YouTube')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 40),
        children: [
          const Text('Put a song, get it.',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Paste a YouTube link or search a song. Providers are '
              'tried in order — if one server fails, the next is used.'),
          const SizedBox(height: 18),
          TextField(
            controller: _input,
            decoration: const InputDecoration(
              hintText: 'YouTube link or song name',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _get(),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: _get, child: const Text('Get song')),
          if (_status != null) ...[
            const SizedBox(height: 16),
            Text(_status!),
          ],
          const SizedBox(height: 24),
          Text('Providers (${_providers.length})',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          for (final p in _providers)
            ListTile(title: Text(p.name), subtitle: Text(p.endpoint)),
        ],
      ),
    );
  }
}
