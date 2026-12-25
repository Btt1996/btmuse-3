// The other phone's library (BT Sea mockup 05): glass rows with
// generated covers (thumbnails are a deferred phase — no artwork crosses
// in 3.2), sizes, gold selection checks, one clear Transfer button.
// "Original quality. Nothing leaves your two phones." Play and queue act
// ON the other phone; Transfer pulls here; "Send mine" pushes with the
// other phone's explicit consent.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/btt_theme.dart';
import '../../app/widgets/btt_artwork.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import 'connect_library.dart';
import 'connect_offer_dialog.dart';
import 'connect_service.dart';

class ConnectLibraryScreen extends StatefulWidget {
  const ConnectLibraryScreen(
      {super.key, required this.service, required this.deviceId});
  final ConnectService service;
  final String deviceId;

  @override
  State<ConnectLibraryScreen> createState() => _ConnectLibraryScreenState();
}

class _ConnectLibraryScreenState extends State<ConnectLibraryScreen> {
  final TextEditingController _search = TextEditingController();
  Timer? _debounce;
  bool _mine = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _transferring = false;
  String? _error;
  ConnectLibraryIndex? _index;
  String _source = 'library';
  String? _playlistId;
  List<ConnectRemoteTrack> _tracks = const [];
  List<ConnectLocalTrack> _local = const [];
  Set<String> _localShas = const {};
  String? _snapshot;
  int _page = 0;
  int _pages = 1;
  int _total = 0;
  final Map<String, ConnectRemoteTrack> _selected = {};

  ConnectService get service => widget.service;
  String get _query => _search.text.trim();

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _localShas = await service.localSha256s();
      _index = await service.fetchIndex(widget.deviceId);
      await _loadPage(0, fresh: true);
    } on ConnectFeatureException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not read that library.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadPage(int page, {bool fresh = false}) async {
    try {
      final result = await service.fetchPage(widget.deviceId,
          source: _source,
          playlistId: _playlistId,
          query: _query,
          page: page,
          snapshot: fresh ? null : _snapshot);
      if (!mounted) return;
      setState(() {
        _snapshot = result.snapshot;
        _page = result.page;
        _pages = result.pages;
        _total = result.total;
        _tracks = fresh ? result.tracks : [..._tracks, ...result.tracks];
        _error = null;
      });
    } on ConnectFeatureException catch (e) {
      if (e.code == 'snapshot_expired' && !fresh) {
        await _loadPage(0, fresh: true);
        return;
      }
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _loadMine() async {
    setState(() => _loading = true);
    final local = await service.localTracks(query: _query);
    if (!mounted) return;
    setState(() {
      _local = local;
      _loading = false;
      _error = null;
    });
  }

  void _pickSource(String source, [String? playlistId]) {
    setState(() {
      _source = source;
      _playlistId = playlistId;
      _snapshot = null;
      _loading = true;
    });
    unawaited(_loadPage(0, fresh: true).whenComplete(() {
      if (mounted) setState(() => _loading = false);
    }));
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      if (_mine) {
        unawaited(_loadMine());
      } else {
        _snapshot = null;
        unawaited(_loadPage(0, fresh: true));
      }
    });
  }

  void _say(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _play(ConnectRemoteTrack track, int index) async {
    try {
      await service.playOnPeer(widget.deviceId, track,
          source: _source,
          playlistId: _playlistId,
          query: _query,
          queueIndex: _source == 'queue' ? index : null);
      _say('Playing on ${service.peer(widget.deviceId)?.name ?? 'that phone'}');
    } on ConnectFeatureException catch (e) {
      _say(e.message);
      if (e.code == 'gone') unawaited(_loadAll());
    }
  }

  Future<void> _queue(ConnectRemoteTrack track, bool next) async {
    try {
      await service.queueOnPeer(widget.deviceId, track, next: next);
      _say(next ? 'Plays next there' : 'Added to the end of its queue');
    } on ConnectFeatureException catch (e) {
      _say(e.message);
    }
  }

  /// 4.2 (item 2): "Download all" — pulls every song in the list that is
  /// not already on this phone, for every list (library, favourites,
  /// queue, playlists). Loads any remaining pages first so "all" is the
  /// whole list, not just the page on screen.
  Future<void> _downloadAll() async {
    if (_transferring || _mine) return;
    if (_tracks.isEmpty) return;
    try {
      if (_page + 1 < _pages) {
        setState(() => _loadingMore = true);
        var guard = 0;
        while (_page + 1 < _pages && guard++ < 50) {
          await _loadPage(_page + 1);
        }
        if (mounted) setState(() => _loadingMore = false);
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
    if (!mounted) return;
    final toPull = _tracks
        .where((t) => !(t.sha256.isNotEmpty && _localShas.contains(t.sha256)))
        .toList();
    if (toPull.isEmpty) {
      _say('Everything in this list is already on this phone.');
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..addEntries(toPull.map((t) => MapEntry(t.id, t)));
    });
    await _transfer();
  }

  Future<void> _transfer() async {
    final tracks = _selected.values.toList();
    if (tracks.isEmpty || _transferring) return;
    var confirmedLarge = false;
    final large = tracks
        .where((t) => t.fileSizeBytes > connectLargeTransferBytes)
        .toList();
    if (large.isNotEmpty) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Large file'),
          content: Text(
              '${large.map((t) => '"${t.title}" (${connectFormatBytes(t.fileSizeBytes)})').join(', ')} '
              'is over 100 MB. Transfer it at original quality?\n\n$connectForegroundLine'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Transfer')),
          ],
        ),
      );
      if (yes != true) return;
      confirmedLarge = true;
    }
    setState(() => _transferring = true);
    final outcomes = await service.pullMany(widget.deviceId, tracks,
        confirmedLarge: confirmedLarge);
    if (!mounted) return;
    _localShas = await service.localSha256s();
    setState(() {
      _transferring = false;
      _selected.removeWhere(
          (id, t) => t.sha256.isNotEmpty && _localShas.contains(t.sha256));
    });
    final done = outcomes.where((o) => o.ok).length;
    final failed = outcomes.where((o) => !o.ok).toList();
    _say(failed.isEmpty
        ? '$done of ${tracks.length} here now.'
        : '$done of ${tracks.length} here. ${failed.first.title}: ${failed.first.message}');
  }

  Future<void> _send(ConnectLocalTrack track) async {
    if (track.fileSizeBytes > connectLargeTransferBytes) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Large file'),
          content: Text(
              '"${track.title}" is ${connectFormatBytes(track.fileSizeBytes)}. '
              'The other phone still has to accept it.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Offer it')),
          ],
        ),
      );
      if (yes != true) return;
    }
    _say('Waiting for the other phone to accept…');
    final outcome = await service.pushTrack(widget.deviceId, track.id);
    _say(outcome.message);
  }

  @override
  Widget build(BuildContext context) {
    return ConnectOfferListener(
      service: service,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          title: const BtEyebrow('Connect · Library'),
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh, size: 20),
              onPressed: () => unawaited(_mine ? _loadMine() : _loadAll()),
            ),
          ],
        ),
        body: SeaBackground(
          child: ListenableBuilder(
            listenable: service,
            builder: (context, _) {
              final peer = service.peer(widget.deviceId);
              if (peer == null) {
                return _message('Not reachable. $connectForegroundLine');
              }
              return Column(
                children: [
                  Expanded(child: _content(peer.name)),
                  if (!_mine) _transferBar(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _message(String s) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(s,
            style: TextStyle(
                color: BttColors.textSecondary, fontSize: 13.5, height: 1.5)),
      );

  Widget _content(String peerName) {
    final text = Theme.of(context).textTheme;
    final transfer = service.transferFor(widget.deviceId);
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
      children: [
        BtEyebrow(_mine ? 'Send from this phone' : 'On $peerName'),
        const SizedBox(height: BttSpacing.s8),
        Text(_mine ? 'Your library' : '$peerName\'s library',
            style: text.displayMedium),
        const SizedBox(height: BttSpacing.s8),
        Text(
          'Original quality. Nothing leaves your two phones.',
          style: TextStyle(color: BttColors.gold, fontSize: 13.5),
        ),
        const SizedBox(height: BttSpacing.s16),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(peerName)),
            const ButtonSegment(value: true, label: Text('Send mine')),
          ],
          selected: {_mine},
          onSelectionChanged: (s) {
            setState(() => _mine = s.first);
            if (_mine && _local.isEmpty) unawaited(_loadMine());
          },
        ),
        const SizedBox(height: BttSpacing.s16),
        TextField(
          controller: _search,
          onChanged: _onSearch,
          decoration: InputDecoration(
            hintText: _mine ? 'Search your library' : 'Search on $peerName',
            prefixIcon: const Icon(Icons.search, size: 19),
            isDense: true,
          ),
        ),
        if (!_mine) ...[
          const SizedBox(height: BttSpacing.s12),
          _sourceChips(),
        ],
        if (transfer != null) ...[
          const SizedBox(height: BttSpacing.s16),
          _progressCard(transfer),
        ],
        const SizedBox(height: BttSpacing.s16),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_error != null)
          _message(_error!)
        else if (_mine)
          ..._localRows()
        else ...[
          if (_tracks.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed:
                    _transferring || _loadingMore ? null : () => unawaited(_downloadAll()),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text('Download all (${_tracks.length})'),
              ),
            ),
          if (_tracks.isEmpty)
            _message(_query.isEmpty
                ? 'Nothing here yet.'
                : 'Nothing on $peerName matches "$_query".')
          else
            for (var i = 0; i < _tracks.length; i++) _remoteRow(_tracks[i], i),
          if (_page + 1 < _pages) ...[
            const SizedBox(height: BttSpacing.s16),
            OutlinedButton(
              onPressed: _loadingMore
                  ? null
                  : () async {
                      setState(() => _loadingMore = true);
                      await _loadPage(_page + 1);
                      if (mounted) setState(() => _loadingMore = false);
                    },
              child: Text('More (${_tracks.length} of $_total)'),
            ),
          ],
        ],
        const SizedBox(height: BttSpacing.s24),
        Text(
            'Covers here are generated — artwork does not transfer in 3.2, '
            'and a song received on Android keeps generated art. '
            '$connectForegroundLine $connectTrustedWifiLine',
            style: TextStyle(
                color: BttColors.textMuted, fontSize: 12.5, height: 1.45)),
      ],
    );
  }

  Widget _sourceChips() {
    final index = _index;
    Widget chip(String label, String source, [String? playlistId]) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text(label),
            selected: _source == source && _playlistId == playlistId,
            selectedColor: BttColors.gold.withValues(alpha: 0.22),
            onSelected: (_) => _pickSource(source, playlistId),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        chip('Library${index == null ? '' : ' · ${index.total}'}', 'library'),
        chip('Favourites${index == null ? '' : ' · ${index.favorites}'}',
            'favorites'),
        chip('Queue${index == null ? '' : ' · ${index.queueLength}'}', 'queue'),
        for (final p in index?.playlists ?? const <ConnectPlaylistSummary>[])
          chip('${p.name} · ${p.count}', 'playlist', p.id),
      ]),
    );
  }

  Widget _progressCard(ConnectTransferInfo t) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: btGlassDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(
                '${t.direction == ConnectTransferDirection.receiving ? 'Receiving' : 'Sending'}'
                '${t.batchTotal != null && t.batchTotal! > 1 ? ' ${t.batchIndex} of ${t.batchTotal}' : ''}'
                ' · ${t.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: BttColors.textPrimary, fontSize: 13.5),
              ),
            ),
            TextButton(
              onPressed: () =>
                  unawaited(service.cancelTransfer(widget.deviceId)),
              child: const Text('Cancel'),
            ),
          ]),
          const SizedBox(height: BttSpacing.s8),
          LinearProgressIndicator(
            value: t.fraction,
            color: BttColors.gold,
            backgroundColor: BttColors.borderStrong,
          ),
          const SizedBox(height: BttSpacing.s8),
          Text(
              '${connectFormatBytes(t.bytesDone)} of ${connectFormatBytes(t.totalBytes)}',
              style: TextStyle(color: BttColors.textMuted, fontSize: 12.5)),
        ],
      ),
    );
  }

  Widget _remoteRow(ConnectRemoteTrack track, int index) {
    final here = track.sha256.isNotEmpty && _localShas.contains(track.sha256);
    final selected = _selected.containsKey(track.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: btGlassDecoration(radius: 18, shadow: false),
      child: Row(
        children: [
          BttArtwork(seed: track.id, size: 48, radius: 12),
          const SizedBox(width: BttSpacing.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: BttColors.textPrimary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  [
                    if (track.artist.isNotEmpty) track.artist,
                    if (track.durationSeconds > 0)
                      connectFormatDuration(track.durationSeconds),
                    connectFormatBytes(track.fileSizeBytes),
                    if (track.format.isNotEmpty) track.format,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(color: BttColors.textSecondary, fontSize: 12.5),
                ),
                if (here)
                  Text('Already on this phone',
                      style: TextStyle(color: BttColors.gold, fontSize: 11.5)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Play on the other phone',
            icon: Icon(Icons.play_arrow, color: BttColors.gold),
            onPressed: () => unawaited(_play(track, index)),
          ),
          PopupMenuButton<String>(
            tooltip: 'Queue there',
            icon: Icon(Icons.more_vert, color: BttColors.textMuted, size: 19),
            onSelected: (v) => unawaited(_queue(track, v == 'next')),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'next', child: Text('Play next there')),
              PopupMenuItem(value: 'end', child: Text('Add to its queue')),
            ],
          ),
          InkWell(
            customBorder: const CircleBorder(),
            onTap: here
                ? null
                : () => setState(() => selected
                    ? _selected.remove(track.id)
                    : _selected[track.id] = track),
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: selected ? btDiscGradient() : null,
                border: Border.all(
                    color: here ? BttColors.borderSubtle : BttColors.gold),
              ),
              child: selected
                  ? Icon(Icons.check, size: 17, color: BttColors.bgObsidian)
                  : here
                      ? Icon(Icons.check, size: 15, color: BttColors.textMuted)
                      : null,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _localRows() {
    if (_local.isEmpty) return [_message('Nothing to send here yet.')];
    return [
      for (final track in _local)
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: btGlassDecoration(radius: 18, shadow: false),
          child: Row(
            children: [
              BttArtwork(seed: track.id, size: 48, radius: 12),
              const SizedBox(width: BttSpacing.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: BttColors.textPrimary,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600)),
                    Text(
                      [
                        if (track.artist.isNotEmpty) track.artist,
                        connectFormatBytes(track.fileSizeBytes),
                        if (track.format.isNotEmpty) track.format,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: BttColors.textSecondary, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: service.transferFor(widget.deviceId) == null
                    ? () => unawaited(_send(track))
                    : null,
                icon: const Icon(Icons.north_east, size: 16),
                label: const Text('Send'),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _transferBar() {
    final count = _selected.length;
    final bytes =
        _selected.values.fold<int>(0, (sum, t) => sum + t.fileSizeBytes);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: BttColors.gold,
            foregroundColor: BttColors.bgObsidian,
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed:
              count == 0 || _transferring ? null : () => unawaited(_transfer()),
          child: Text(_transferring
              ? 'Transferring…'
              : count == 0
                  ? 'Select songs to transfer'
                  : 'Transfer $count ${count == 1 ? 'song' : 'songs'} · ${connectFormatBytes(bytes)}'),
        ),
      ),
    );
  }
}
