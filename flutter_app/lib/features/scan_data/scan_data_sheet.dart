import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/app_providers.dart';
import '../../app/sharbon/sharbon_signals.dart';
import '../../app/theme/btt_theme.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import '../../data/models/track.dart';
import 'cover_sources.dart';
import 'scan_data_service.dart';

/// Scan data of song sheet: scanning / choose candidate / done /
/// not found / error. btbg55 glass, Charbon-free surface (he thinks
/// in the player behind it).
Future<void> showScanDataSheet(
    BuildContext context, WidgetRef ref, Track track) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => ScanDataSheet(track: track),
  );
}

class ScanDataSheet extends ConsumerStatefulWidget {
  const ScanDataSheet({super.key, required this.track, this.service});
  final Track track;
  final ScanDataService? service;
  @override
  ConsumerState<ScanDataSheet> createState() => _ScanDataSheetState();
}

class _ScanDataSheetState extends ConsumerState<ScanDataSheet> {
  String _state = 'scanning';
  String _message = 'Looking for this song\'s real cover…';
  List<CoverCandidate> _candidates = const [];

  ScanDataService get _service =>
      widget.service ??
      ScanDataService(library: ref.read(libraryRepositoryProvider));

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    sharbonBusyDelta(1);
    try {
      final r = await _service.scan(widget.track);
      if (!mounted) return;
      setState(() {
        _candidates = r.candidates;
        _message = r.message ?? '';
        _state = switch (r.outcome) {
          ScanOutcome.embedded || ScanOutcome.sidecarOnly => 'done',
          ScanOutcome.needsChoice => 'choose',
          ScanOutcome.notFound => 'notfound',
          ScanOutcome.sourceError => 'error',
        };
      });
      if (_state == 'done') ref.invalidate(libraryTracksProvider);
      sharbonBusyDelta(-1);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = 'error';
        _message = 'Scan failed: $e';
      });
      sharbonBusyDelta(-1);
    }
  }

  Future<void> _pick(CoverCandidate c) async {
    setState(() {
      _state = 'scanning';
      _message = 'Sticking the cover inside the song…';
    });
    try {
      final r = await _service.applyCandidate(widget.track, c);
      if (!mounted) return;
      setState(() {
        _state = 'done';
        _message = r.message ?? 'Done.';
      });
      ref.invalidate(libraryTracksProvider);
      sharbonBusyDelta(-1);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = 'error';
        _message = 'Could not embed: $e';
      });
      sharbonBusyDelta(-1);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: btGlassDecoration(radius: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Scan data of song',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontFamily: 'btsansfont', color: BttColors.textPrimary)),
          const SizedBox(height: 4),
          Text('${widget.track.title} · ${widget.track.artist}',
              style: TextStyle(
                  color: BttColors.textPrimary.withValues(alpha: 0.82))),
          const SizedBox(height: 16),
          if (_state == 'scanning') ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
          ],
          if (_state == 'choose')
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _candidates.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, i) {
                  final c = _candidates[i];
                  return GestureDetector(
                    onTap: () => _pick(c),
                    child: Column(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Image.network(c.coverUrl,
                            width: 96,
                            height: 96,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                                width: 96,
                                height: 96,
                                color: BttColors.textPrimary
                                    .withValues(alpha: 0.08),
                                child: const Icon(Icons.music_note_rounded))),
                      ),
                      const SizedBox(height: 6),
                      SizedBox(
                          width: 96,
                          child: Text(
                              c.artist.isEmpty
                                  ? c.title
                                  : '${c.title} · ${c.artist}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11))),
                    ]),
                  );
                },
              ),
            ),
          Text(_message,
              style: TextStyle(
                  color: BttColors.textPrimary.withValues(alpha: 0.85))),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(_state == 'done' ? 'Done' : 'Close'),
            ),
          ),
        ],
      ),
    );
  }
}
