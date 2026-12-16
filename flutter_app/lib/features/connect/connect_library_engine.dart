// Btmus Connect 3.2 — library browse, play-on-other and phone-to-phone
// music transfer, all on the existing authenticated v1 channel.
//
// Why the same channel (audit §4): mutual HMAC, strict sequence and
// replay protection already exist, no second port/handshake to get
// wrong, and the node's one-connection-per-device dedupe fights a
// second socket anyway. The costs are honest: binary is double-base64
// (~1.79x on the wire) and payloads are authenticated PLAINTEXT — on a
// trusted home Wi-Fi WPA2/3 covers the air, but anyone who can sniff
// the LAN segment can read listings and files. The UI says so; vetted
// AEAD is a later phase, never a hand-rolled cipher.
//
// Flow control lives here because the transport has no backpressure:
// 24 KiB chunks, at most 8 unacked, so a pause command waits behind at
// most ~350 KB and a song is never buffered whole in memory. SHA-256
// dedup happens before any bytes, a `.part` file resumes after a drop,
// and nothing is imported before size + SHA + magic bytes pass.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'connect_library.dart';
import 'connect_node.dart';
import 'connect_protocol.dart';

class _Snapshot {
  _Snapshot(this.id, this.key, this.tracks) : createdAt = DateTime.now();
  final String id;
  final String key;
  final List<ConnectRemoteTrack> tracks;
  final DateTime createdAt;
}

class _Transfer {
  _Transfer({
    required this.peerId,
    required this.xferId,
    required this.track,
    required this.size,
    required this.sha256,
    required this.direction,
    this.file,
  });

  final String peerId;
  final String xferId;
  final ConnectRemoteTrack track;
  final int size;
  final String sha256;
  final ConnectTransferDirection direction;

  /// Sender: the local source. Receiver: null ([part] instead).
  final File? file;
  File? part;
  IOSink? sink;
  int sent = 0;
  int acked = 0;
  int received = 0;
  bool accepted = false;
  bool finished = false;
  Timer? acceptTimer;
  Completer<void>? windowSignal;
  DateTime lastProgressNotify = DateTime.fromMillisecondsSinceEpoch(0);
  final Completer<ConnectTransferOutcome> outcome =
      Completer<ConnectTransferOutcome>();

  int get bytesDone =>
      direction == ConnectTransferDirection.sending ? acked : received;
}

class ConnectLibraryEngine implements ConnectNodeExtension {
  ConnectLibraryEngine({
    required this.host,
    required this.stagingDirectory,
    bool sharing = true,
    this.browseTimeout = const Duration(seconds: 5),
    this.metaTimeout = const Duration(seconds: 30),
    this.offerTimeout = const Duration(seconds: 60),
    this.offerCooldown = const Duration(seconds: 5),
    this.snapshotLifetime = const Duration(minutes: 5),
  }) : _sharing = sharing;

  final ConnectLibraryHost host;
  final Future<Directory> Function() stagingDirectory;
  final Duration browseTimeout;

  /// Longer than browse: the owner may hash a legacy file on demand.
  final Duration metaTimeout;
  final Duration offerTimeout;
  final Duration offerCooldown;
  final Duration snapshotLifetime;

  ConnectNode? _node;
  bool _sharing;
  final Random _random = Random.secure();
  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<String, _Snapshot> _snapshots = {}; // one per peer
  final Map<String, List<DateTime>> _browseTimes = {};
  final Map<String, _Transfer> _transfers = {}; // one active per peer
  final Set<String> _reserved = {}; // peers mid-handshake of a transfer
  final Map<String, DateTime> _offerCooldownUntil = {};
  ConnectPendingOffer? _pendingOffer;
  Timer? _offerTimer;
  int _snapshotCounter = 0;
  int _libraryRevision = 0;
  ({String peerId, int index, int total, bool cancelled})? _batch;

  Stream<void> get changes => _changes.stream;
  bool get sharing => _sharing;

  /// Bumped after every received import, so the app layer can refresh
  /// the library providers (there is no library change stream).
  int get libraryRevision => _libraryRevision;
  ConnectPendingOffer? get pendingOffer => _pendingOffer;

  List<ConnectTransferInfo> get transfers => [
        for (final t in _transfers.values)
          ConnectTransferInfo(
            peerId: t.peerId,
            peerName: _node?.peer(t.peerId)?.name ?? 'Phone',
            xferId: t.xferId,
            title: t.track.title,
            direction: t.direction,
            bytesDone: t.bytesDone,
            totalBytes: t.size,
            batchIndex: _batch?.peerId == t.peerId ? _batch!.index : null,
            batchTotal: _batch?.peerId == t.peerId ? _batch!.total : null,
          ),
      ];

  ConnectTransferInfo? transferFor(String peerId) {
    for (final t in transfers) {
      if (t.peerId == peerId) return t;
    }
    return null;
  }

  @override
  List<String> get caps =>
      _sharing ? const [connectCapLibrary, connectCapTransfer] : const [];

  @override
  void attach(ConnectNode node) {
    _node = node;
    unawaited(_sweepStaleParts());
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// The Connect-screen toggle. Off omits the caps (the other phone sees
  /// "sharing is off", never a dead button), drops snapshots and any
  /// pending offer, and refuses new browse/pull requests. A transfer
  /// already running is allowed to finish or be cancelled explicitly.
  void setSharing(bool value) {
    if (_sharing == value) return;
    _sharing = value;
    if (!value) {
      _snapshots.clear();
      final pending = _pendingOffer;
      if (pending != null) {
        _clearPendingOffer();
        _node?.sendTo(pending.peerId, 'xfer.decline', {
          'xferId': pending.xferId,
          'reason': 'not_shared',
        });
      }
    }
    _node?.broadcastPresence();
    _notify();
  }

  Future<void> _sweepStaleParts() async {
    try {
      final dir = await stagingDirectory();
      if (!await dir.exists()) return;
      final cutoff = DateTime.now().subtract(const Duration(days: 7));
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        if (!entry.path.endsWith('.part') && !entry.path.endsWith('.json')) {
          continue;
        }
        if ((await entry.stat()).modified.isBefore(cutoff)) {
          await entry.delete().catchError((_) => entry);
        }
      }
    } catch (_) {
      // Staging sweep is best-effort; a missing dir is the normal case.
    }
  }

  // ── Client: caps, requests, browse, play ─────────────────────────────

  ConnectPeer _requirePeer(String peerId, String cap) {
    final peer = _node?.peer(peerId);
    if (peer == null) {
      throw const ConnectFeatureException(
        'unreachable',
        'That phone is not reachable on this Wi-Fi.',
      );
    }
    if (!peer.caps.contains(cap)) {
      // 3.2+ without caps = sharing off there; anything older (or a
      // presence with no caps field at all) needs the update.
      final m = RegExp(r'Btmus (\d+)\.(\d+)').firstMatch(peer.app);
      final major = int.tryParse(m?.group(1) ?? '') ?? 0;
      final minor = int.tryParse(m?.group(2) ?? '') ?? 0;
      if (major > 3 || (major == 3 && minor >= 2)) {
        throw ConnectFeatureException(
          'not_shared',
          'Library sharing is off on ${peer.name}. Turn it on in Connect there.',
        );
      }
      throw ConnectFeatureException(
        'update_peer',
        'Update Btmus on ${peer.name} to browse its library.',
      );
    }
    return peer;
  }

  Future<ConnectMessage> _request(
    String peerId,
    String type,
    Map<String, Object?> body, {
    Duration? timeout,
  }) async {
    final node = _node;
    if (node == null) {
      throw const ConnectFeatureException(
        'unreachable',
        'Connect is not running.',
      );
    }
    try {
      return await node.request(
        peerId,
        type,
        body,
        timeout: timeout ?? browseTimeout,
      );
    } on TimeoutException {
      throw const ConnectFeatureException(
        'timeout',
        'The other phone did not answer. Keep Btmus open '
            '(or playing) on both phones and try again.',
      );
    } on StateError {
      throw const ConnectFeatureException(
        'unreachable',
        'That phone is not reachable on this Wi-Fi.',
      );
    }
  }

  void _throwIfError(ConnectMessage m) {
    if (m.type == 'lib.error' || m.type == 'xfer.error') {
      final code = connectCleanText(m.body['code'], 40);
      throw ConnectFeatureException(
        code.isEmpty ? 'error' : code,
        _codeMessage(code),
      );
    }
  }

  String _codeMessage(String code) => switch (code) {
        'not_shared' => 'Library sharing is off on that phone.',
        'gone' => 'That track is no longer on the other phone.',
        'missing_file' => 'That track\'s file is missing on the other phone.',
        'busy' => 'A transfer with that phone is already running.',
        'rate_limited' => 'Too many requests — wait a second and retry.',
        'snapshot_expired' => 'The list changed — refreshing it.',
        'too_large' => 'That file is over the 1 GB transfer limit.',
        'too_small' => 'That file is too small to be a song.',
        'invalid' => 'That request was not valid.',
        _ => 'The other phone could not do that.',
      };

  Future<ConnectLibraryIndex> fetchIndex(String peerId) async {
    _requirePeer(peerId, connectCapLibrary);
    final m = await _request(peerId, 'lib.index', const {});
    _throwIfError(m);
    int asInt(Object? v) => v is num ? v.toInt().clamp(0, 1000000) : 0;
    final playlists = <ConnectPlaylistSummary>[];
    final raw = m.body['playlists'];
    if (raw is List) {
      for (final entry in raw.take(connectIndexMaxPlaylists)) {
        if (entry is! Map) continue;
        final j = entry.cast<String, Object?>();
        if (!connectValidWireId(j['id'])) continue;
        playlists.add(
          ConnectPlaylistSummary(
            id: j['id'] as String,
            name: connectCleanText(j['name'], 120),
            count: asInt(j['count']),
          ),
        );
      }
    }
    final label = connectCleanText(m.body['queueLabel'], 120);
    return ConnectLibraryIndex(
      total: asInt(m.body['total']),
      favorites: asInt(m.body['favorites']),
      playlists: playlists,
      queueLength: asInt(m.body['queueLength']),
      queueLabel: label.isEmpty ? null : label,
    );
  }

  /// One page of 50. Pass [snapshot] from the previous page so the list
  /// cannot shift under the user while paging.
  Future<ConnectLibraryPage> fetchPage(
    String peerId, {
    String source = 'library',
    String? playlistId,
    String query = '',
    int page = 0,
    String? snapshot,
  }) async {
    _requirePeer(peerId, connectCapLibrary);
    final m = await _request(peerId, 'lib.list', {
      'source': source,
      if (playlistId != null) 'playlistId': playlistId,
      'query': connectCleanText(query, 100),
      'page': page,
      if (snapshot != null && snapshot.isNotEmpty) 'snapshot': snapshot,
    });
    _throwIfError(m);
    int asInt(Object? v) => v is num ? v.toInt().clamp(0, 1000000) : 0;
    final tracks = <ConnectRemoteTrack>[];
    final raw = m.body['tracks'];
    if (raw is List) {
      for (final entry in raw.take(connectLibraryPageSize)) {
        final track = ConnectRemoteTrack.fromJson(entry);
        if (track != null) tracks.add(track);
      }
    }
    return ConnectLibraryPage(
      snapshot: connectCleanText(m.body['snapshot'], 64),
      page: asInt(m.body['page']),
      pages: max(1, asInt(m.body['pages'])),
      total: asInt(m.body['total']),
      tracks: tracks,
    );
  }

  /// Play [track] ON THE OTHER PHONE, addressed by the owner's id; the
  /// owner reconstructs the queue context itself.
  Future<void> playOnPeer(
    String peerId,
    ConnectRemoteTrack track, {
    String source = 'library',
    String? playlistId,
    String query = '',
    int? queueIndex,
  }) async {
    _requirePeer(peerId, connectCapLibrary);
    final m = await _request(peerId, 'lib.play', {
      'trackId': track.id,
      'source': source,
      if (playlistId != null) 'playlistId': playlistId,
      'query': connectCleanText(query, 100),
      if (queueIndex != null) 'queueIndex': queueIndex,
    });
    _throwIfError(m);
    if (m.body['ok'] != true) {
      final code = connectCleanText(m.body['code'], 40);
      throw ConnectFeatureException(
        code.isEmpty ? 'error' : code,
        _codeMessage(code),
      );
    }
  }

  Future<void> queueOnPeer(
    String peerId,
    ConnectRemoteTrack track, {
    required bool next,
  }) async {
    _requirePeer(peerId, connectCapLibrary);
    final m = await _request(peerId, 'lib.queue', {
      'trackId': track.id,
      'mode': next ? 'next' : 'end',
    });
    _throwIfError(m);
    if (m.body['ok'] != true) {
      final code = connectCleanText(m.body['code'], 40);
      throw ConnectFeatureException(
        code.isEmpty ? 'error' : code,
        _codeMessage(code),
      );
    }
  }

  // ── Server: browse / play / queue ─────────────────────────────────────

  bool _browseRateLimited(String peerId) {
    final now = DateTime.now();
    final times = _browseTimes[peerId] ??= [];
    times.removeWhere((t) => now.difference(t) > const Duration(seconds: 1));
    if (times.length >= 10) return true;
    times.add(now);
    return false;
  }

  void _libError(String peerId, Object? req, String code) {
    if (req is String) {
      _node?.sendTo(peerId, 'lib.error', {'req': req, 'code': code});
    }
  }

  /// Bodies stay well under the frame cap even with pathological Arabic
  /// metadata: text shrinks before the send-side guard ever has to drop
  /// a reply. Track ids are never truncated.
  Map<String, Object?> _fitTracksBody(
    Map<String, Object?> base,
    List<ConnectRemoteTrack> tracks,
  ) {
    for (final chars in const [200, 120, 80, 40, 20]) {
      final body = {
        ...base,
        'tracks': [for (final t in tracks) t.truncated(chars).toJson()],
      };
      if (utf8.encode(jsonEncode(body)).length <= 42000) return body;
    }
    return {
      ...base,
      'tracks': [for (final t in tracks) t.truncated(20).toJson()],
    };
  }

  Future<List<ConnectLocalTrack>> _contextTracks(
    String source, {
    String? playlistId,
    String query = '',
  }) async {
    switch (source) {
      case 'favorites':
        return host.tracks(query: query, favoritesOnly: true);
      case 'queue':
        return _filter(host.queueTracks(), query);
      case 'playlist':
        final playlists = await host.playlists();
        ConnectLocalPlaylist? playlist;
        for (final p in playlists) {
          if (p.id == playlistId) playlist = p;
        }
        if (playlist == null) return const [];
        final byId = {for (final t in await host.tracks()) t.id: t};
        return _filter([
          for (final id in playlist.trackIds)
            if (byId[id] != null) byId[id]!,
        ], query);
      default:
        return host.tracks(query: query);
    }
  }

  List<ConnectLocalTrack> _filter(List<ConnectLocalTrack> tracks, String q) {
    final needle = q.trim().toLowerCase();
    if (needle.isEmpty) return tracks;
    return tracks
        .where(
          (t) =>
              t.title.toLowerCase().contains(needle) ||
              t.artist.toLowerCase().contains(needle) ||
              t.album.toLowerCase().contains(needle),
        )
        .toList();
  }

  Future<void> _serveIndex(ConnectPeer peer, Map<String, Object?> body) async {
    final req = body['req'];
    if (req is! String) return;
    final all = await host.tracks();
    final playlists = <Map<String, Object?>>[
      for (final p in (await host.playlists())
          .where((p) => connectValidWireId(p.id))
          .take(connectIndexMaxPlaylists))
        {
          'id': p.id,
          'name': connectCleanText(p.name, 80),
          'count': p.trackIds.length,
        },
    ];
    Map<String, Object?> build() => {
          'req': req,
          'total': all.length,
          'favorites': all.where((t) => t.isFavorite).length,
          'playlists': playlists,
          'queueLength': host.queueTracks().length,
          'queueLabel': connectCleanText(host.queueLabel, 80),
        };
    while (playlists.isNotEmpty &&
        utf8.encode(jsonEncode(build())).length > 42000) {
      playlists.removeLast();
    }
    _node?.sendTo(peer.deviceId, 'lib.index.result', build());
  }

  Future<void> _serveList(ConnectPeer peer, Map<String, Object?> body) async {
    final req = body['req'];
    if (req is! String) return;
    const sources = {'library', 'favorites', 'playlist', 'queue'};
    final source =
        sources.contains(body['source']) ? body['source'] as String : 'library';
    final playlistId = connectValidWireId(body['playlistId'])
        ? body['playlistId'] as String
        : null;
    final query = connectCleanText(body['query'], 100);
    final page = body['page'] is num
        ? (body['page'] as num).toInt().clamp(0, 100000)
        : 0;
    final key = '$source|${playlistId ?? ''}|$query';
    final existing = _snapshots[peer.deviceId];
    final fresh = existing != null &&
        DateTime.now().difference(existing.createdAt) < snapshotLifetime;
    final wanted = body['snapshot'];
    _Snapshot snapshot;
    if (wanted is String && wanted.isNotEmpty) {
      if (!fresh || existing.id != wanted || existing.key != key) {
        _libError(peer.deviceId, req, 'snapshot_expired');
        return;
      }
      snapshot = existing;
    } else if (fresh && existing.key == key && page > 0) {
      snapshot = existing;
    } else {
      final tracks = await _contextTracks(
        source,
        playlistId: playlistId,
        query: query,
      );
      snapshot = _Snapshot(
        's${++_snapshotCounter}-${_random.nextInt(1 << 30)}',
        key,
        [
          for (final t in tracks)
            if (connectValidWireId(t.id)) t.toRemote(),
        ].take(connectSnapshotMaxTracks).toList(),
      );
      _snapshots[peer.deviceId] = snapshot;
    }
    final total = snapshot.tracks.length;
    final pages = max(
      1,
      (total + connectLibraryPageSize - 1) ~/ connectLibraryPageSize,
    );
    final start = page * connectLibraryPageSize;
    final slice = start >= total
        ? const <ConnectRemoteTrack>[]
        : snapshot.tracks.sublist(
            start,
            min(total, start + connectLibraryPageSize),
          );
    _node?.sendTo(
      peer.deviceId,
      'lib.list.result',
      _fitTracksBody({
        'req': req,
        'snapshot': snapshot.id,
        'page': page,
        'pages': pages,
        'total': total,
      }, slice),
    );
  }

  Future<void> _servePlay(ConnectPeer peer, Map<String, Object?> body) async {
    final req = body['req'];
    if (req is! String) return;
    void result(bool ok, [String? code]) => _node?.sendTo(
          peer.deviceId,
          'lib.play.result',
          {'req': req, 'ok': ok, if (code != null) 'code': code},
        );
    if (!connectValidWireId(body['trackId'])) return result(false, 'invalid');
    final track = await host.trackById(body['trackId'] as String);
    if (track == null) return result(false, 'gone');
    if (!await File(track.localFilePath).exists()) {
      return result(false, 'missing_file');
    }
    final source =
        body['source'] is String ? body['source'] as String : 'library';
    final playlistId = connectValidWireId(body['playlistId'])
        ? body['playlistId'] as String
        : null;
    final query = connectCleanText(body['query'], 100);
    var context = source == 'single'
        ? <ConnectLocalTrack>[track]
        : await _contextTracks(
            const {'library', 'favorites', 'playlist', 'queue'}.contains(source)
                ? source
                : 'library',
            playlistId: playlistId,
            query: query,
          );
    var index = -1;
    // Queues can repeat a track: honour the tapped position only when it
    // still points at that track.
    final queueIndex =
        body['queueIndex'] is num ? (body['queueIndex'] as num).toInt() : null;
    if (source == 'queue' &&
        queueIndex != null &&
        queueIndex >= 0 &&
        queueIndex < context.length &&
        context[queueIndex].id == track.id) {
      index = queueIndex;
    } else {
      index = context.indexWhere((t) => t.id == track.id);
    }
    if (index < 0) {
      // Still exists, just no longer in that context: play it alone
      // rather than failing the tap.
      context = [track];
      index = 0;
    }
    var label = 'Connect · Library';
    if (source == 'playlist') {
      for (final p in await host.playlists()) {
        if (p.id == playlistId) label = p.name;
      }
    } else if (source == 'favorites') {
      label = 'Connect · Favourites';
    } else if (source == 'queue') {
      label = host.queueLabel ?? 'Queue';
    }
    try {
      await host.playQueue(context, index, label);
    } catch (_) {
      return result(false, 'error');
    }
    result(true);
    _node?.broadcastState();
  }

  Future<void> _serveQueue(ConnectPeer peer, Map<String, Object?> body) async {
    final req = body['req'];
    if (req is! String) return;
    void result(bool ok, [String? code]) => _node?.sendTo(
          peer.deviceId,
          'lib.queue.result',
          {'req': req, 'ok': ok, if (code != null) 'code': code},
        );
    if (!connectValidWireId(body['trackId'])) return result(false, 'invalid');
    final track = await host.trackById(body['trackId'] as String);
    if (track == null) return result(false, 'gone');
    if (!await File(track.localFilePath).exists()) {
      return result(false, 'missing_file');
    }
    try {
      await host.queueTrack(track, next: body['mode'] == 'next');
    } catch (_) {
      return result(false, 'error');
    }
    result(true);
    _node?.broadcastState();
  }

  // ── Transfer: one state machine, pull and push ────────────────────────

  String _newXferId() => List<int>.generate(
        16,
        (_) => _random.nextInt(256),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  Future<String> _hashFile(File file) async =>
      (await sha256.bind(file.openRead()).first).toString();

  /// Validates a local track for sending. A legacy row with no hash is
  /// hashed on demand — nothing transfers without a SHA-256.
  Future<({ConnectRemoteTrack track, int size, String sha, File file})>
      _prepareLocal(ConnectLocalTrack local) async {
    final file = File(local.localFilePath);
    if (!await file.exists()) {
      throw const ConnectFeatureException(
        'missing_file',
        'That track\'s file is missing on this phone.',
      );
    }
    final size = await file.length();
    if (size > connectMaxTransferBytes) {
      throw const ConnectFeatureException(
        'too_large',
        'That file is over the 1 GB transfer limit.',
      );
    }
    if (size < connectMinTransferBytes) {
      throw const ConnectFeatureException(
        'too_small',
        'That file is too small to be a song.',
      );
    }
    final sha = connectSha256Pattern.hasMatch(local.sha256)
        ? local.sha256
        : await _hashFile(file);
    return (
      track: local.toRemote().copyWith(fileSizeBytes: size, sha256: sha),
      size: size,
      sha: sha,
      file: file,
    );
  }

  /// Parses xfer.meta / xfer.offer. Peer strings are cleaned here and
  /// never touch a filesystem path (staging is named by validated SHA).
  ({String xferId, ConnectRemoteTrack track, int size, String sha})? _parseMeta(
    Map<String, Object?> body,
  ) {
    final track = ConnectRemoteTrack.fromJson(body['track']);
    final sha = body['sha256'];
    final size = body['size'];
    if (!connectValidWireId(body['xferId']) ||
        track == null ||
        sha is! String ||
        !connectSha256Pattern.hasMatch(sha) ||
        size is! num) {
      return null;
    }
    return (
      xferId: body['xferId'] as String,
      track: track.copyWith(fileSizeBytes: size.toInt(), sha256: sha),
      size: size.toInt(),
      sha: sha,
    );
  }

  ConnectTransferOutcome _outcome(String code, String title) =>
      ConnectTransferOutcome(
          code,
          switch (code) {
            'imported' => 'Added to this phone\'s library.',
            'duplicate' => 'Already on this phone.',
            'declined' => 'The other phone declined.',
            'cancelled' => 'Transfer cancelled.',
            'disconnected' =>
              'Connection lost — tap again and it resumes where it stopped.',
            'hash_mismatch' =>
              'The received file did not match its checksum, so nothing '
                  'was imported. Try again.',
            'invalid_audio' => 'The received file was not valid audio, '
                'so nothing was imported.',
            'needs_confirmation' => 'That file is over 100 MB.',
            'timeout' => 'The other phone did not answer in time.',
            _ => _codeMessage(code),
          },
          title: title);

  Future<void> _finish(
    _Transfer t,
    ConnectTransferOutcome outcome, {
    bool deletePart = false,
  }) async {
    if (t.finished) return;
    t.finished = true;
    t.acceptTimer?.cancel();
    _signalWindow(t);
    if (_transfers[t.peerId] == t) _transfers.remove(t.peerId);
    final sink = t.sink;
    t.sink = null;
    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
    }
    if (deletePart && t.part != null) await _deletePart(t.part!);
    if (!t.outcome.isCompleted) t.outcome.complete(outcome);
    _notify();
  }

  Future<void> _deletePart(File part) async {
    for (final f in [
      part,
      File('${part.path.substring(0, part.path.length - 5)}.json'),
    ]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  void _signalWindow(_Transfer t) {
    final signal = t.windowSignal;
    t.windowSignal = null;
    if (signal != null && !signal.isCompleted) signal.complete();
  }

  void _progress(_Transfer t) {
    final now = DateTime.now();
    if (t.bytesDone >= t.size ||
        now.difference(t.lastProgressNotify) >
            const Duration(milliseconds: 100)) {
      t.lastProgressNotify = now;
      _notify();
    }
  }

  void _armAcceptTimer(_Transfer t, Duration limit) {
    t.acceptTimer = Timer(limit, () {
      if (!t.accepted && !t.finished) {
        _node?.sendTo(t.peerId, 'xfer.cancel', {
          'xferId': t.xferId,
          'reason': 'timeout',
        });
        unawaited(_finish(t, _outcome('timeout', t.track.title)));
      }
    });
  }

  /// Pull one track. The tap that called this IS the receiving consent;
  /// [confirmedLarge] is the extra yes for a file over 100 MB.
  Future<ConnectTransferOutcome> pull(
    String peerId,
    ConnectRemoteTrack track, {
    bool confirmedLarge = false,
  }) async {
    try {
      _requirePeer(peerId, connectCapTransfer);
    } on ConnectFeatureException catch (e) {
      return ConnectTransferOutcome(e.code, e.message, title: track.title);
    }
    if (_transfers.containsKey(peerId) || _reserved.contains(peerId)) {
      return _outcome('busy', track.title);
    }
    if (track.fileSizeBytes > connectLargeTransferBytes && !confirmedLarge) {
      return _outcome('needs_confirmation', track.title);
    }
    _reserved.add(peerId);
    final ConnectMessage m;
    try {
      m = await _request(
          peerId,
          'xfer.want',
          {
            'trackId': track.id,
          },
          timeout: metaTimeout);
    } on ConnectFeatureException catch (e) {
      return ConnectTransferOutcome(e.code, e.message, title: track.title);
    } finally {
      _reserved.remove(peerId);
    }
    if (m.type == 'xfer.error') {
      final code = connectCleanText(m.body['code'], 40);
      return _outcome(code.isEmpty ? 'error' : code, track.title);
    }
    final meta = _parseMeta(m.body);
    if (meta == null) return _outcome('error', track.title);
    void decline(String reason) => _node?.sendTo(peerId, 'xfer.decline', {
          'xferId': meta.xferId,
          'reason': reason,
        });
    if (meta.size > connectMaxTransferBytes) {
      decline('too_large');
      return _outcome('too_large', meta.track.title);
    }
    if (meta.size < connectMinTransferBytes) {
      decline('too_small');
      return _outcome('too_small', meta.track.title);
    }
    if (meta.size > connectLargeTransferBytes && !confirmedLarge) {
      decline('needs_confirmation');
      return _outcome('needs_confirmation', meta.track.title);
    }
    // Dedup BEFORE any bytes move.
    if (await host.hasSha256(meta.sha)) {
      decline('have_it');
      return _outcome('duplicate', meta.track.title);
    }
    if (_transfers.containsKey(peerId)) {
      decline('busy');
      return _outcome('busy', meta.track.title);
    }
    return _receive(peerId, meta.xferId, meta.track, meta.size, meta.sha);
  }

  /// Sequential multi-select: one active transfer, "3 of 12", cancel
  /// stops the rest. Duplicates and failures are reported per track,
  /// never silently skipped.
  Future<List<ConnectTransferOutcome>> pullMany(
    String peerId,
    List<ConnectRemoteTrack> tracks, {
    bool confirmedLarge = false,
  }) async {
    final outcomes = <ConnectTransferOutcome>[];
    for (var i = 0; i < tracks.length; i++) {
      _batch = (
        peerId: peerId,
        index: i + 1,
        total: tracks.length,
        cancelled: false,
      );
      _notify();
      final outcome = await pull(
        peerId,
        tracks[i],
        confirmedLarge: confirmedLarge,
      );
      outcomes.add(outcome);
      if (_batch?.cancelled == true || outcome.code == 'disconnected') break;
    }
    _batch = null;
    _notify();
    return outcomes;
  }

  /// Push one of this phone's tracks. The other phone must explicitly
  /// accept; nothing is sent before that.
  Future<ConnectTransferOutcome> push(
    String peerId,
    String localTrackId,
  ) async {
    try {
      _requirePeer(peerId, connectCapTransfer);
    } on ConnectFeatureException catch (e) {
      return ConnectTransferOutcome(e.code, e.message);
    }
    if (_transfers.containsKey(peerId) || _reserved.contains(peerId)) {
      return _outcome('busy', '');
    }
    final local = await host.trackById(localTrackId);
    if (local == null) return _outcome('gone', '');
    _reserved.add(peerId);
    final ({
      ConnectRemoteTrack track,
      int size,
      String sha,
      File file
    }) prepared;
    try {
      prepared = await _prepareLocal(local);
    } on ConnectFeatureException catch (e) {
      return ConnectTransferOutcome(e.code, e.message, title: local.title);
    } finally {
      _reserved.remove(peerId);
    }
    final t = _Transfer(
      peerId: peerId,
      xferId: _newXferId(),
      track: prepared.track,
      size: prepared.size,
      sha256: prepared.sha,
      direction: ConnectTransferDirection.sending,
      file: prepared.file,
    );
    _transfers[peerId] = t;
    _armAcceptTimer(t, offerTimeout + const Duration(seconds: 15));
    _notify();
    final sent = _node?.sendTo(peerId, 'xfer.offer', {
          'xferId': t.xferId,
          'track': t.track.toJson(),
          'size': t.size,
          'sha256': t.sha256,
        }) ??
        false;
    if (!sent) {
      await _finish(t, _outcome('disconnected', t.track.title));
    }
    return t.outcome.future;
  }

  Future<ConnectTransferOutcome> _receive(
    String peerId,
    String xferId,
    ConnectRemoteTrack track,
    int size,
    String sha,
  ) async {
    final t = _Transfer(
      peerId: peerId,
      xferId: xferId,
      track: track,
      size: size,
      sha256: sha,
      direction: ConnectTransferDirection.receiving,
    );
    try {
      final dir = await stagingDirectory();
      await dir.create(recursive: true);
      // Staging name is the validated SHA only — no peer string is ever
      // part of a path.
      final part = File('${dir.path}/$sha.part');
      final sidecar = File('${dir.path}/$sha.json');
      var offset = 0;
      if (await part.exists()) {
        var resumable = false;
        try {
          final saved = (jsonDecode(await sidecar.readAsString()) as Map)
              .cast<String, Object?>();
          resumable = saved['size'] == size && saved['sha256'] == sha;
        } catch (_) {
          resumable = false;
        }
        final length = await part.length();
        if (resumable && length <= size) {
          offset = length; // resume; final SHA catches a corrupt part
        } else {
          await _deletePart(part);
        }
      }
      await sidecar.writeAsString(
        jsonEncode({
          'size': size,
          'sha256': sha,
          'title': track.title,
          'peerName': _node?.peer(peerId)?.name ?? 'Phone',
          'startedAtMs': DateTime.now().millisecondsSinceEpoch,
        }),
      );
      t.part = part;
      t.received = offset;
      t.sink = part.openWrite(mode: FileMode.append);
    } catch (_) {
      _node?.sendTo(peerId, 'xfer.decline', {
        'xferId': xferId,
        'reason': 'storage',
      });
      return ConnectTransferOutcome(
        'error',
        'This phone could not prepare storage for the transfer.',
        title: track.title,
      );
    }
    _transfers[peerId] = t;
    _notify();
    final sent = _node?.sendTo(peerId, 'xfer.accept', {
          'xferId': xferId,
          'offset': t.received,
        }) ??
        false;
    if (!sent) {
      await _finish(t, _outcome('disconnected', track.title));
    }
    return t.outcome.future;
  }

  Future<void> _pump(_Transfer t) async {
    RandomAccessFile? raf;
    try {
      raf = await t.file!.open();
      await raf.setPosition(t.sent);
      while (!t.finished && t.sent < t.size) {
        // The backpressure the transport lacks: never more than 8
        // unacked chunks in flight.
        while (!t.finished &&
            (t.sent - t.acked + connectChunkBytes - 1) ~/ connectChunkBytes >=
                connectAckWindowChunks) {
          t.windowSignal ??= Completer<void>();
          await t.windowSignal!.future;
        }
        if (t.finished) break;
        final bytes = await raf.read(min(connectChunkBytes, t.size - t.sent));
        if (bytes.isEmpty) {
          _node?.sendTo(t.peerId, 'xfer.cancel', {
            'xferId': t.xferId,
            'reason': 'source_changed',
          });
          await _finish(t, _outcome('error', t.track.title));
          return;
        }
        final sent = _node?.sendTo(t.peerId, 'xfer.chunk', {
              'xferId': t.xferId,
              'offset': t.sent,
              'data': base64Encode(bytes),
            }) ??
            false;
        if (!sent) {
          await _finish(t, _outcome('disconnected', t.track.title));
          return;
        }
        t.sent += bytes.length;
      }
      while (!t.finished && t.acked < t.size) {
        t.windowSignal ??= Completer<void>();
        await t.windowSignal!.future;
      }
      if (!t.finished) {
        _node?.sendTo(t.peerId, 'xfer.done', {'xferId': t.xferId});
      }
    } catch (_) {
      if (!t.finished) {
        _node?.sendTo(t.peerId, 'xfer.cancel', {
          'xferId': t.xferId,
          'reason': 'error',
        });
        await _finish(t, _outcome('error', t.track.title));
      }
    } finally {
      await raf?.close().catchError((_) => raf!);
    }
  }

  /// Cancel from this phone. An explicit cancel deletes the partial;
  /// only a disconnect keeps it for resume.
  Future<void> cancelTransfer(String peerId) async {
    if (_batch?.peerId == peerId) {
      final b = _batch!;
      _batch = (
        peerId: b.peerId,
        index: b.index,
        total: b.total,
        cancelled: true,
      );
    }
    final t = _transfers[peerId];
    if (t == null) return;
    _node?.sendTo(peerId, 'xfer.cancel', {
      'xferId': t.xferId,
      'reason': 'cancelled',
    });
    await _finish(t, _outcome('cancelled', t.track.title), deletePart: true);
  }

  void _clearPendingOffer() {
    _offerTimer?.cancel();
    _offerTimer = null;
    _pendingOffer = null;
  }

  /// Explicit consent, given in the UI. Returns the transfer's outcome.
  Future<ConnectTransferOutcome> acceptPendingOffer() async {
    final pending = _pendingOffer;
    if (pending == null) return _outcome('error', '');
    _clearPendingOffer();
    _notify();
    if (_transfers.containsKey(pending.peerId)) {
      _node?.sendTo(pending.peerId, 'xfer.decline', {
        'xferId': pending.xferId,
        'reason': 'busy',
      });
      return _outcome('busy', pending.track.title);
    }
    return _receive(
      pending.peerId,
      pending.xferId,
      pending.track,
      pending.sizeBytes,
      pending.sha256,
    );
  }

  void declinePendingOffer() {
    final pending = _pendingOffer;
    if (pending == null) return;
    _clearPendingOffer();
    _offerCooldownUntil[pending.peerId] = DateTime.now().add(offerCooldown);
    _node?.sendTo(pending.peerId, 'xfer.decline', {
      'xferId': pending.xferId,
      'reason': 'declined',
    });
    _notify();
  }

  // ── Incoming messages ─────────────────────────────────────────────────

  @override
  Future<void> handle(ConnectPeer peer, ConnectMessage m) async {
    final body = m.body;
    // Frames of a transfer already running always process, even if
    // sharing was just turned off; new work is what the toggle refuses.
    switch (m.type) {
      case 'xfer.accept':
        return _onAccept(peer, body);
      case 'xfer.chunk':
        return _onChunk(peer, body);
      case 'xfer.ack':
        return _onAck(peer, body);
      case 'xfer.done':
        return _onDone(peer, body);
      case 'xfer.result':
        return _onResult(peer, body);
      case 'xfer.decline':
        return _onDecline(peer, body);
      case 'xfer.cancel':
        return _onCancel(peer, body);
    }
    if (!_sharing) {
      if (m.type.startsWith('lib.')) {
        _libError(peer.deviceId, body['req'], 'not_shared');
      } else if (m.type == 'xfer.want' && body['req'] is String) {
        _node?.sendTo(peer.deviceId, 'xfer.error', {
          'req': body['req'],
          'code': 'not_shared',
        });
      } else if (m.type == 'xfer.offer' && connectValidWireId(body['xferId'])) {
        _node?.sendTo(peer.deviceId, 'xfer.decline', {
          'xferId': body['xferId'],
          'reason': 'not_shared',
        });
      }
      return;
    }
    switch (m.type) {
      case 'lib.index':
      case 'lib.list':
      case 'lib.play':
      case 'lib.queue':
        if (_browseRateLimited(peer.deviceId)) {
          _libError(peer.deviceId, body['req'], 'rate_limited');
          return;
        }
        return switch (m.type) {
          'lib.index' => _serveIndex(peer, body),
          'lib.list' => _serveList(peer, body),
          'lib.play' => _servePlay(peer, body),
          _ => _serveQueue(peer, body),
        };
      case 'xfer.want':
        return _onWant(peer, body);
      case 'xfer.offer':
        return _onOffer(peer, body);
      default:
        return; // Unknown authenticated types stay non-fatal.
    }
  }

  _Transfer? _active(
    ConnectPeer peer,
    Map<String, Object?> body,
    ConnectTransferDirection direction,
  ) {
    final t = _transfers[peer.deviceId];
    if (t == null || t.finished || t.direction != direction) return null;
    return body['xferId'] == t.xferId ? t : null;
  }

  Future<void> _onWant(ConnectPeer peer, Map<String, Object?> body) async {
    final req = body['req'];
    if (req is! String) return;
    void error(String code) =>
        _node?.sendTo(peer.deviceId, 'xfer.error', {'req': req, 'code': code});
    if (_transfers.containsKey(peer.deviceId) ||
        _reserved.contains(peer.deviceId)) {
      return error('busy');
    }
    if (!connectValidWireId(body['trackId'])) return error('invalid');
    final local = await host.trackById(body['trackId'] as String);
    if (local == null) return error('gone');
    _reserved.add(peer.deviceId);
    final ({
      ConnectRemoteTrack track,
      int size,
      String sha,
      File file
    }) prepared;
    try {
      prepared = await _prepareLocal(local);
    } on ConnectFeatureException catch (e) {
      return error(e.code);
    } finally {
      _reserved.remove(peer.deviceId);
    }
    final t = _Transfer(
      peerId: peer.deviceId,
      xferId: _newXferId(),
      track: prepared.track,
      size: prepared.size,
      sha256: prepared.sha,
      direction: ConnectTransferDirection.sending,
      file: prepared.file,
    );
    _transfers[peer.deviceId] = t;
    _armAcceptTimer(t, const Duration(seconds: 90));
    _notify();
    _node?.sendTo(peer.deviceId, 'xfer.meta', {
      'req': req,
      'xferId': t.xferId,
      'track': t.track.toJson(),
      'size': t.size,
      'sha256': t.sha256,
    });
  }

  Future<void> _onOffer(ConnectPeer peer, Map<String, Object?> body) async {
    final meta = _parseMeta(body);
    if (meta == null) return;
    void decline(String reason) => _node?.sendTo(
          peer.deviceId,
          'xfer.decline',
          {'xferId': meta.xferId, 'reason': reason},
        );
    if (meta.size > connectMaxTransferBytes) return decline('too_large');
    if (meta.size < connectMinTransferBytes) return decline('too_small');
    if (_pendingOffer != null ||
        _transfers.containsKey(peer.deviceId) ||
        _reserved.contains(peer.deviceId)) {
      return decline('busy');
    }
    final cooldown = _offerCooldownUntil[peer.deviceId];
    if (cooldown != null && DateTime.now().isBefore(cooldown)) {
      return decline('cooldown');
    }
    if (await host.hasSha256(meta.sha)) return decline('have_it');
    _pendingOffer = ConnectPendingOffer(
      peerId: peer.deviceId,
      peerName: peer.name,
      xferId: meta.xferId,
      track: meta.track,
      sizeBytes: meta.size,
      sha256: meta.sha,
      expiresAt: DateTime.now().add(offerTimeout),
    );
    _offerTimer = Timer(offerTimeout, () {
      // Backgrounded or ignored: the offer simply times out. No
      // notification machinery in 3.2, and no silent accept, ever.
      final pending = _pendingOffer;
      if (pending == null || pending.xferId != meta.xferId) return;
      _clearPendingOffer();
      _offerCooldownUntil[peer.deviceId] = DateTime.now().add(offerCooldown);
      decline('timeout');
      _notify();
    });
    _notify();
  }

  void _onAccept(ConnectPeer peer, Map<String, Object?> body) {
    final t = _active(peer, body, ConnectTransferDirection.sending);
    if (t == null || t.accepted) return;
    final offset = body['offset'] is num ? (body['offset'] as num).toInt() : -1;
    if (offset < 0 || offset > t.size) {
      _node?.sendTo(peer.deviceId, 'xfer.cancel', {
        'xferId': t.xferId,
        'reason': 'protocol',
      });
      unawaited(_finish(t, _outcome('error', t.track.title)));
      return;
    }
    t.accepted = true;
    t.acceptTimer?.cancel();
    t.sent = offset;
    t.acked = offset;
    _notify();
    // Not awaited: acks must keep flowing through the node's serialized
    // extension chain while the pump runs.
    unawaited(_pump(t));
  }

  void _onAck(ConnectPeer peer, Map<String, Object?> body) {
    final t = _active(peer, body, ConnectTransferDirection.sending);
    if (t == null || body['received'] is! num) return;
    final received = (body['received'] as num).toInt();
    if (received <= t.acked) return;
    t.acked = min(received, t.sent);
    _signalWindow(t);
    _progress(t);
  }

  Future<void> _onChunk(ConnectPeer peer, Map<String, Object?> body) async {
    final t = _active(peer, body, ConnectTransferDirection.receiving);
    if (t == null) return; // wrong xferId / no transfer: never written
    Future<void> abort() async {
      _node?.sendTo(peer.deviceId, 'xfer.cancel', {
        'xferId': t.xferId,
        'reason': 'protocol',
      });
      await _finish(t, _outcome('error', t.track.title), deletePart: true);
    }

    final offset = body['offset'] is num ? (body['offset'] as num).toInt() : -1;
    final data = body['data'];
    if (offset != t.received || data is! String) return abort();
    List<int> bytes;
    try {
      bytes = base64Decode(data);
    } catch (_) {
      return abort();
    }
    if (bytes.isEmpty ||
        bytes.length > connectChunkBytes ||
        t.received + bytes.length > t.size) {
      return abort(); // declared size is enforced, chunk by chunk
    }
    try {
      t.sink!.add(bytes);
      await t.sink!.flush();
    } catch (_) {
      // ENOSPC and friends: clean error, partial removed, no invented
      // free-space check.
      _node?.sendTo(peer.deviceId, 'xfer.cancel', {
        'xferId': t.xferId,
        'reason': 'storage',
      });
      await _finish(
        t,
        ConnectTransferOutcome(
          'error',
          'This phone could not write the file (storage full?).',
          title: t.track.title,
        ),
        deletePart: true,
      );
      return;
    }
    t.received += bytes.length;
    _node?.sendTo(peer.deviceId, 'xfer.ack', {
      'xferId': t.xferId,
      'received': t.received,
    });
    _progress(t);
  }

  Future<void> _onDone(ConnectPeer peer, Map<String, Object?> body) async {
    final t = _active(peer, body, ConnectTransferDirection.receiving);
    if (t == null) return;
    void result(String code) => _node?.sendTo(peer.deviceId, 'xfer.result', {
          'xferId': t.xferId,
          'ok': code == 'imported' || code == 'duplicate',
          'code': code,
        });
    if (t.received != t.size) {
      result('error');
      await _finish(t, _outcome('disconnected', t.track.title));
      return; // partial kept: a re-tap resumes it
    }
    final sink = t.sink;
    t.sink = null;
    await sink?.flush().catchError((_) {});
    await sink?.close().catchError((_) {});
    final part = t.part!;
    if (await _hashFile(part) != t.sha256) {
      result('hash_mismatch');
      await _finish(
        t,
        _outcome('hash_mismatch', t.track.title),
        deletePart: true,
      );
      return;
    }
    final String imported;
    try {
      imported = await host.importReceived(part, t.track);
    } catch (_) {
      result('invalid_audio');
      await _finish(
        t,
        _outcome('invalid_audio', t.track.title),
        deletePart: true,
      );
      return;
    }
    await _deletePart(part); // sidecar; production import consumed the part
    if (imported == 'imported') _libraryRevision++;
    result(imported == 'duplicate' ? 'duplicate' : 'imported');
    await _finish(
      t,
      _outcome(
        imported == 'duplicate' ? 'duplicate' : 'imported',
        t.track.title,
      ),
    );
  }

  Future<void> _onResult(ConnectPeer peer, Map<String, Object?> body) async {
    final t = _active(peer, body, ConnectTransferDirection.sending);
    if (t == null) return;
    final code = connectCleanText(body['code'], 40);
    await _finish(
      t,
      code == 'imported'
          ? ConnectTransferOutcome(
              'imported',
              'Added to ${peer.name}\'s library.',
              title: t.track.title,
            )
          : _outcome(code.isEmpty ? 'error' : code, t.track.title),
    );
  }

  Future<void> _onDecline(ConnectPeer peer, Map<String, Object?> body) async {
    final t = _active(peer, body, ConnectTransferDirection.sending);
    if (t == null) return;
    final reason = connectCleanText(body['reason'], 40);
    await _finish(
      t,
      _outcome(
          switch (reason) {
            'have_it' => 'duplicate',
            'timeout' => 'timeout',
            'too_large' => 'too_large',
            'busy' || 'cooldown' => 'busy',
            'needs_confirmation' => 'needs_confirmation',
            _ => 'declined',
          },
          t.track.title),
    );
  }

  Future<void> _onCancel(ConnectPeer peer, Map<String, Object?> body) async {
    final pending = _pendingOffer;
    if (pending != null &&
        pending.peerId == peer.deviceId &&
        pending.xferId == body['xferId']) {
      _clearPendingOffer();
      _notify();
      return;
    }
    final t = _transfers[peer.deviceId];
    if (t == null || t.finished || body['xferId'] != t.xferId) return;
    await _finish(t, _outcome('cancelled', t.track.title), deletePart: true);
  }

  @override
  void peerDisconnected(String peerId) {
    _snapshots.remove(peerId);
    _reserved.remove(peerId);
    if (_pendingOffer?.peerId == peerId) _clearPendingOffer();
    final t = _transfers[peerId];
    if (t != null) {
      // Partial kept on purpose: Wi-Fi drops resume on the next tap.
      unawaited(_finish(t, _outcome('disconnected', t.track.title)));
    }
    _notify();
  }

  @override
  Future<void> close() async {
    _offerTimer?.cancel();
    for (final t in [..._transfers.values]) {
      await _finish(t, _outcome('disconnected', t.track.title));
    }
    await _changes.close();
  }
}
