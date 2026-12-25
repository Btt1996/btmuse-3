import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers/app_providers.dart';
import '../../app/sea/cover_colour.dart';
import '../../app/sharbon/sharbon_signals.dart';
import '../../app/theme/btt_theme.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import '../../data/models/track.dart';
import 'cover_sources.dart';
import 'scan_data_service.dart';

/// Scan data of song sheet: scanning / choose candidate / done /
/// not found / error / manual entry. A scan never silently
/// overwrites title/artist/album/genre: candidate choice and the
/// confident-match done state both offer an explicit
/// "Save new data to song", and not-found/error show a manual form.
/// btbg55 glass, Charbon-free surface (he thinks in the player
/// behind it).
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
  CoverCandidate? _selected;
  CoverCandidate? _doneCandidate;
  bool _dataSaved = false;
  bool _busy = false;
  late Track _track;

  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  late final TextEditingController _albumCtrl;
  late final TextEditingController _genreCtrl;

  ScanDataService? _resolved;

  /// 4.2 (item 7): resolves the scan service with the user's custom
  /// cover sources included (Settings → Cover check custom source).
  Future<ScanDataService> _service() async {
    if (widget.service != null) return widget.service!;
    return _resolved ??= await ScanDataService.withCustomSources(
        library: ref.read(libraryRepositoryProvider));
  }

  @override
  void initState() {
    super.initState();
    _track = widget.track;
    _titleCtrl = TextEditingController(text: _track.title);
    _artistCtrl = TextEditingController(text: _track.artist);
    _albumCtrl = TextEditingController(text: _track.album);
    _genreCtrl = TextEditingController(text: _track.genre ?? '');
    _run();
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumCtrl.dispose();
    _genreCtrl.dispose();
    super.dispose();
  }

  Future<void> _guarded(Future<void> Function() work) async {
    if (_busy) return;
    _busy = true;
    sharbonBusyDelta(1);
    try {
      await work();
    } finally {
      _busy = false;
      sharbonBusyDelta(-1);
    }
  }

  Future<void> _run() => _guarded(() async {
        try {
          final r = await (await _service()).scan(_track);
          if (!mounted) return;
          setState(() {
            _candidates = r.candidates;
            _selected = null;
            _doneCandidate = r.candidate;
            if (r.track != null) _track = r.track!;
            _message = r.message ?? '';
            _state = switch (r.outcome) {
              ScanOutcome.embedded ||
              ScanOutcome.sidecarOnly ||
              ScanOutcome.metadataSaved ||
              ScanOutcome.metadataDbOnly =>
                'done',
              ScanOutcome.needsChoice => 'choose',
              ScanOutcome.notFound => 'notfound',
              ScanOutcome.sourceError => 'error',
            };
          });
          if (_state == 'done') _propagateSavedCover(r);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _state = 'error';
            _message = 'Scan failed: $e';
          });
        }
      });

  /// Item 5: a saved cover must change the player cover EVERYWHERE,
  /// not just the library list. The artwork path is versioned on
  /// save (scan_data_service), so: refresh the handler's queued
  /// track (player/mini/up-next/lock screen re-emit), drop the
  /// cached sea colour for the track, evict the old file image, and
  /// reload the library.
  void _propagateSavedCover(ScanResult r) {
    final updated = r.track;
    if (updated != null) {
      final oldPath = widget.track.artworkPath;
      CoverColourCache.instance.invalidateTrack(updated.id);
      if (oldPath != null &&
          oldPath.isNotEmpty &&
          oldPath != updated.artworkPath) {
        FileImage(File(oldPath)).evict().ignore();
      }
      try {
        ref.read(audioHandlerProvider).refreshTrackMetadata(updated);
      } catch (_) {
        // No handler in scope (tests): library reload still applies.
      }
    }
    ref.invalidate(libraryTracksProvider);
  }

  void _showDone(ScanResult r) {
    if (!mounted) return;
    setState(() {
      _state = 'done';
      _message = r.message ?? 'Done.';
      if (r.candidate != null) _doneCandidate = r.candidate;
      if (r.track != null) _track = r.track!;
    });
    _propagateSavedCover(r);
  }

  void _showError(String prefix, Object e) {
    if (!mounted) return;
    setState(() {
      _state = 'error';
      _message = '$prefix: $e';
    });
  }

  /// Cover only for the chosen candidate; scanned text data is
  /// offered afterwards in the done state, never auto-written.
  Future<void> _saveCoverOnly(CoverCandidate c) => _guarded(() async {
        setState(() {
          _state = 'scanning';
          _message = 'Sticking the cover inside the song…';
        });
        try {
          final r = await (await _service()).applyCandidate(_track, c);
          if (mounted) _showDone(r);
        } catch (e) {
          _showError('Could not embed', e);
        }
      });

  /// Explicit "Save new data to song": scanned title/artist/album/
  /// genre + cover into the file tags and the library.
  Future<void> _saveCandidateData(CoverCandidate c,
          {required bool coverAlreadyEmbedded}) =>
      _guarded(() async {
        setState(() {
          _state = 'scanning';
          _message = 'Saving the new data into the song…';
        });
        try {
          final r = await (await _service()).saveMetadata(
            _track,
            title: c.title.isEmpty ? _track.title : c.title,
            artist: c.artist.isEmpty ? _track.artist : c.artist,
            album: c.album.isEmpty ? _track.album : c.album,
            genre: c.genre.isEmpty ? _track.genre : c.genre,
            candidate: c,
            downloadCandidateCover: !coverAlreadyEmbedded,
          );
          if (!mounted) return;
          _dataSaved = true;
          _showDone(r);
        } catch (e) {
          _showError('Could not save the new data', e);
        }
      });

  Future<void> _saveManually() => _guarded(() async {
        setState(() {
          _state = 'scanning';
          _message = 'Saving your data into the song…';
        });
        try {
          final r = await (await _service()).saveMetadata(
            _track,
            title: _titleCtrl.text,
            artist: _artistCtrl.text,
            album: _albumCtrl.text,
            genre: _genreCtrl.text,
          );
          if (!mounted) return;
          _dataSaved = true;
          _showDone(r);
        } catch (e) {
          _showError('Could not save manually', e);
        }
      });

  void _enterManually({CoverCandidate? from}) {
    if (!mounted) return;
    if (from != null) {
      _titleCtrl.text = from.title.isEmpty ? _track.title : from.title;
      _artistCtrl.text = from.artist.isEmpty ? _track.artist : from.artist;
      _albumCtrl.text = from.album.isEmpty ? _track.album : from.album;
      _genreCtrl.text = from.genre.isEmpty ? (_track.genre ?? '') : from.genre;
    }
    setState(() {
      _state = 'manual';
      _message = 'Type the song data yourself — it is saved into the '
          'song file and your library (and .btmu backup).';
    });
  }

  bool get _doneCandidateDiffers {
    final c = _doneCandidate;
    if (c == null || _dataSaved) return false;
    return (c.title.isNotEmpty && c.title != _track.title) ||
        (c.artist.isNotEmpty && c.artist != _track.artist) ||
        (c.album.isNotEmpty && c.album != _track.album) ||
        (c.genre.isNotEmpty && c.genre != (_track.genre ?? ''));
  }

  Widget _field(TextEditingController ctrl, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: ctrl,
          style: TextStyle(color: BttColors.textPrimary),
          decoration: InputDecoration(
            labelText: label,
            labelStyle:
                TextStyle(color: BttColors.textPrimary.withValues(alpha: 0.7)),
            isDense: true,
          ),
        ),
      );

  Widget _manualForm() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          _field(_titleCtrl, 'Title'),
          _field(_artistCtrl, 'Artist'),
          _field(_albumCtrl, 'Album'),
          _field(_genreCtrl, 'Genre (optional)'),
          FilledButton(
            onPressed: _busy ? null : _saveManually,
            child: const Text('Save manually'),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      margin: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: btGlassDecoration(radius: 28),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Scan data of song',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontFamily: 'Inter', color: BttColors.textPrimary)),
            const SizedBox(height: 4),
            Text('${_track.title} · ${_track.artist}',
                style: TextStyle(
                    color: BttColors.textPrimary.withValues(alpha: 0.82))),
            const SizedBox(height: 16),
            if (_state == 'scanning') ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
            ],
            if (_state == 'choose') ...[
              SizedBox(
                height: 150,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _candidates.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (_, i) {
                    final c = _candidates[i];
                    final selected = identical(c, _selected);
                    return GestureDetector(
                      onTap: () => setState(() => _selected = c),
                      child: Column(children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: selected
                                  ? BttColors.accentPink
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                          padding: const EdgeInsets.all(2),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Image.network(c.coverUrl,
                                width: 96,
                                height: 96,
                                fit: BoxFit.cover,
                                // Decode at display size: six
                                // candidates at full 1200px was
                                // ~34 MB of bitmaps (items 6/11).
                                cacheWidth: 288,
                                cacheHeight: 288,
                                errorBuilder: (_, __, ___) => Container(
                                    width: 96,
                                    height: 96,
                                    color: BttColors.textPrimary
                                        .withValues(alpha: 0.08),
                                    child:
                                        const Icon(Icons.music_note_rounded))),
                          ),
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
              if (_selected != null) ...[
                const SizedBox(height: 8),
                Text(
                  [
                    _selected!.title,
                    if (_selected!.artist.isNotEmpty) _selected!.artist,
                    if (_selected!.album.isNotEmpty) _selected!.album,
                    if (_selected!.genre.isNotEmpty) _selected!.genre,
                  ].join(' · '),
                  style: TextStyle(
                      color: BttColors.textPrimary.withValues(alpha: 0.9)),
                ),
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : () => _saveCandidateData(_selected!,
                              coverAlreadyEmbedded: false),
                      child: const Text('Save new data to song'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton(
                      onPressed:
                          _busy ? null : () => _saveCoverOnly(_selected!),
                      child: const Text('Save cover only'),
                    ),
                  ),
                ]),
              ],
            ],
            const SizedBox(height: 8),
            Text(_message,
                style: TextStyle(
                    color: BttColors.textPrimary.withValues(alpha: 0.85))),
            if (_state == 'done' && _doneCandidateDiffers) ...[
              const SizedBox(height: 12),
              Text(
                'Scanned data: ${_doneCandidate!.title}'
                '${_doneCandidate!.artist.isEmpty ? '' : ' · ${_doneCandidate!.artist}'}'
                '${_doneCandidate!.album.isEmpty ? '' : ' · ${_doneCandidate!.album}'}'
                '${_doneCandidate!.genre.isEmpty ? '' : ' · ${_doneCandidate!.genre}'}',
                style: TextStyle(
                    color: BttColors.textPrimary.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _saveCandidateData(_doneCandidate!,
                        coverAlreadyEmbedded: true),
                child: const Text('Save scanned title, artist and album'),
              ),
            ],
            if (_state == 'notfound' || _state == 'error' || _state == 'manual')
              _manualForm(),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (_state == 'choose' || _state == 'done')
                  TextButton(
                    onPressed:
                        _busy ? null : () => _enterManually(from: _selected),
                    child: const Text('Enter manually'),
                  ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(_state == 'done' ? 'Done' : 'Close'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
