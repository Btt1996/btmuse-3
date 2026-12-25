// Settings → Cover check custom source (4.2, item 7).
//
// A simple list editor: each entry is a name + URL template with
// {title}/{artist}/{album} placeholders. Validated through SafeUrl and
// the same image check the built-in sources use, so a custom source can
// never point at a local/private host or a non-image response.
import 'package:flutter/material.dart';

import '../../app/theme/btt_theme.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import 'custom_cover_source.dart';

class CustomCoverSourceScreen extends StatefulWidget {
  const CustomCoverSourceScreen({super.key, this.storeOverride});
  final List<CustomCoverSourceConfig>? storeOverride;

  @override
  State<CustomCoverSourceScreen> createState() =>
      _CustomCoverSourceScreenState();
}

class _CustomCoverSourceScreenState extends State<CustomCoverSourceScreen> {
  List<CustomCoverSourceConfig> _sources = const [];
  final _name = TextEditingController();
  final _url = TextEditingController();
  String? _error;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final list = widget.storeOverride ?? await CustomCoverSourceStore.load();
    if (!mounted) return;
    setState(() {
      _sources = list;
      _loaded = true;
    });
  }

  Future<void> _save(List<CustomCoverSourceConfig> next) async {
    if (widget.storeOverride == null) {
      await CustomCoverSourceStore.save(next);
    }
    if (mounted) setState(() => _sources = next);
  }

  Future<void> _add() async {
    final cfg = CustomCoverSourceConfig(
      name: _name.text.trim().isEmpty ? 'Custom source' : _name.text.trim(),
      urlTemplate: _url.text.trim(),
    );
    final problem = cfg.validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    await _save([..._sources, cfg]);
    _name.clear();
    _url.clear();
    if (mounted) setState(() => _error = null);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text('Cover check custom source'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(22, 4, 22, 140),
        children: [
          Text(
            'When Btmus scans a song for its cover, it also tries these '
            'sources. Use {title}, {artist} and {album} as placeholders; '
            'they are URL-encoded for you. A source is only used when it '
            'really returns a JPEG or PNG.',
            style: TextStyle(
                color: BttColors.textSecondary, fontSize: 13, height: 1.45),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: btGlassDecoration(radius: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _name,
                  style: TextStyle(color: BttColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Name (optional)',
                    hintText: 'My covers',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _url,
                  keyboardType: TextInputType.url,
                  style: TextStyle(color: BttColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'URL template *',
                    hintText: 'https://covers.example.com/{artist}/{album}.jpg',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!,
                      style: const TextStyle(color: Color(0xFFFFD9CC))),
                ],
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _add,
                  child: const Text('Add source'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          const BtEyebrow('Your custom sources'),
          const SizedBox(height: 10),
          if (_loaded && _sources.isEmpty)
            Text('No custom source yet — the built-in sources are used.',
                style: TextStyle(color: BttColors.textMuted, fontSize: 13))
          else
            for (final s in _sources)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: btGlassDecoration(radius: 16, shadow: false),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: BttColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(s.urlTemplate,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: BttColors.textSecondary,
                                  fontSize: 12)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () =>
                          _save(_sources.where((e) => e != s).toList()),
                    ),
                  ],
                ),
              ),
          const SizedBox(height: 16),
          Text(
            'Scans run through Btmus\'s safe linker: local and private '
            'addresses are refused, responses are capped at 500 KB and '
            'must be a valid image.',
            style: TextStyle(
                color: BttColors.textMuted, fontSize: 12.5, height: 1.45),
          ),
        ],
      ),
    );
  }
}
