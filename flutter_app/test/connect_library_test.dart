// Btmus 3.2 Connect library + transfer over real loopback TCP: actual
// sockets, handshake, MAC, sequence, chunking and .part files. Only the
// library/handler are in-memory (the engine reaches them through
// ConnectLibraryHost by design); importFile itself is repository code,
// so the fake import records bytes and can reject invalid audio.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btmu/features/connect/connect_library.dart';
import 'package:btmu/features/connect/connect_library_engine.dart';
import 'package:btmu/features/connect/connect_node.dart';
import 'package:btmu/features/connect/connect_protocol.dart';
import 'package:btmu/features/connect/connect_transport.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = 'BT-TEST-TEST-TEST-TEST-TEST';

class _Host implements ConnectLibraryHost {
  final List<ConnectLocalTrack> library = [];
  final List<ConnectLocalPlaylist> playlistRows = [];
  List<ConnectLocalTrack> queue = [];
  final Set<String> knownShas = {};
  final Map<String, List<int>> imported = {};
  ({List<String> ids, int index, String label})? played;
  final List<(String, bool)> queued = [];

  @override
  Future<List<ConnectLocalTrack>> tracks(
      {String? query, bool favoritesOnly = false}) async {
    final q = (query ?? '').trim().toLowerCase();
    return library.where((t) {
      if (favoritesOnly && !t.isFavorite) return false;
      if (q.isEmpty) return true;
      return t.title.toLowerCase().contains(q) ||
          t.artist.toLowerCase().contains(q) ||
          t.album.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Future<List<ConnectLocalPlaylist>> playlists() async => playlistRows;

  @override
  Future<ConnectLocalTrack?> trackById(String id) async {
    for (final t in library) {
      if (t.id == id) return t;
    }
    return null;
  }

  @override
  Future<bool> hasSha256(String sha) async => knownShas.contains(sha);

  @override
  List<ConnectLocalTrack> queueTracks() => queue;

  @override
  String? get queueLabel => 'Test queue';

  @override
  Future<void> playQueue(List<ConnectLocalTrack> tracks, int initialIndex,
      String sourceLabel) async {
    played = (
      ids: [for (final t in tracks) t.id],
      index: initialIndex,
      label: sourceLabel
    );
  }

  @override
  Future<void> queueTrack(ConnectLocalTrack track, {required bool next}) async {
    queued.add((track.id, next));
  }

  @override
  Future<String> importReceived(File staged, ConnectRemoteTrack track) async {
    if (track.title.startsWith('BAD')) {
      throw const FormatException('not audio');
    }
    imported[track.id] = await staged.readAsBytes();
    knownShas.add(track.sha256);
    return 'imported';
  }
}

/// Records wire lines (and can slow chunks) without changing the protocol.
class _Tap implements ConnectChannel {
  _Tap(this.inner, this.events);
  final ConnectChannel inner;
  final List<String> events;
  final List<String> sentLines = [];
  Duration chunkDelay = Duration.zero;
  Future<void> _chain = Future<void>.value();

  @override
  Stream<List<int>> get incoming => inner.incoming;

  @override
  void add(List<int> bytes) {
    final line = utf8.decode(bytes).trim();
    sentLines.add(line);
    var type = '';
    try {
      type = (jsonDecode(line) as Map)['type'] as String? ?? '';
    } catch (_) {}
    events.add(type);
    // Every frame rides the same chain, so a delayed chunk can never be
    // overtaken by a later sequence number.
    final delay = type == 'xfer.chunk' ? chunkDelay : Duration.zero;
    _chain = _chain.then((_) async {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      try {
        inner.add(bytes);
      } catch (_) {}
    });
  }

  @override
  Future<void> close() => inner.close();

  List<Map<String, Object?>> bodiesOf(String type) => [
        for (final line in sentLines)
          if ((jsonDecode(line) as Map)['type'] == type)
            (jsonDecode(utf8.decode(base64Decode(
                    (jsonDecode(line) as Map)['data'] as String))) as Map)
                .cast<String, Object?>(),
      ];
}

List<int> _bytes(int n, [int seed = 7]) =>
    List<int>.generate(n, (i) => (i * 31 + seed) % 256);

Future<ConnectLocalTrack> _track(Directory dir, String id, String title,
    {int size = 4096,
    int seed = 7,
    bool emptySha = false,
    bool favorite = false,
    String artist = 'Artist',
    bool writeFile = true,
    int? declaredSize}) async {
  final bytes = _bytes(size, seed);
  final file = File('${dir.path}/$id.mp3');
  if (writeFile) await file.writeAsBytes(bytes);
  return ConnectLocalTrack(
    id: id,
    title: title,
    artist: artist,
    album: 'Album',
    durationSeconds: 180,
    localFilePath: file.path,
    format: 'MP3',
    fileSizeBytes: declaredSize ?? size,
    sha256: emptySha ? '' : sha256.convert(bytes).toString(),
    isFavorite: favorite,
  );
}

ConnectRemoteTrack _remote(ConnectLocalTrack t) => t.toRemote();

class _Pair {
  _Pair(this.dir, this.aHost, this.bHost, this.a, this.b, this.aEngine,
      this.bEngine, this.events);
  final Directory dir;
  final _Host aHost;
  final _Host bHost;
  final ConnectNode a;
  final ConnectNode b;
  final ConnectLibraryEngine? aEngine;
  final ConnectLibraryEngine? bEngine;
  final List<String> events;
  ServerSocket? server;
  _Tap? aTap;
  _Tap? bTap;
  ConnectConnection? connection;

  Future<void> link() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server!.listen((s) {
      bTap = _Tap(SocketConnectChannel(s), events);
      b.attachResponder(bTap!);
    });
    final socket =
        await Socket.connect(InternetAddress.loopbackIPv4, server!.port);
    aTap = _Tap(SocketConnectChannel(socket), events);
    connection = a.attachInitiator(aTap!);
    await _until(() => a.peer('dev-b')?.state != null, 'a sees b');
    await _until(() => b.peer('dev-a')?.state != null, 'b sees a');
  }

  Future<void> dispose() async {
    await server?.close();
    await a.close();
    await b.close();
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}

Future<void> _until(bool Function() ok, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!ok()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<_Pair> _pair(
    {bool bIs31 = false,
    Duration offerTimeout = const Duration(seconds: 60)}) async {
  final dir = await Directory.systemTemp.createTemp('btmus-connect-');
  final aHost = _Host();
  final bHost = _Host();
  ConnectLibraryEngine engine(_Host host, String name) => ConnectLibraryEngine(
        host: host,
        stagingDirectory: () async => Directory('${dir.path}/$name-incoming'),
        offerTimeout: offerTimeout,
        offerCooldown: Duration.zero,
      );
  final aEngine = engine(aHost, 'a');
  final bEngine = bIs31 ? null : engine(bHost, 'b');
  ConnectNode node(String id, String name, ConnectLibraryEngine? e,
          {String app = 'Btmus 3.2'}) =>
      ConnectNode(
        deviceId: id,
        connectId: _id,
        deviceName: name,
        platform: 'test',
        stateProvider: () => const ConnectPlaybackState(title: 'Song'),
        onCommand: (_) async => true,
        extension: e,
        appVersion: app,
        heartbeatInterval: const Duration(hours: 1),
        deadAfter: const Duration(hours: 1),
      );
  final pair = _Pair(
      dir,
      aHost,
      bHost,
      node('dev-a', 'Android', aEngine),
      node('dev-b', 'iPhone', bEngine, app: bIs31 ? 'Btmus 3.1' : 'Btmus 3.2'),
      aEngine,
      bEngine, []);
  await pair.link();
  return pair;
}

void main() {
  test('caps: 3.1 peer gets update message and no library frames', () async {
    final p = await _pair(bIs31: true);
    expect(p.a.peer('dev-b')!.caps, isEmpty);
    expect(p.a.peer('dev-b')!.app, 'Btmus 3.1');
    await expectLater(
        p.aEngine!.fetchIndex('dev-b'),
        throwsA(isA<ConnectFeatureException>()
            .having((e) => e.code, 'code', 'update_peer')
            .having((e) => e.message, 'message',
                contains('Update Btmus on iPhone'))));
    expect(p.aTap!.sentLines.join(), isNot(contains('lib.')));
    // Remote control still works across versions.
    expect(p.a.sendCommand('dev-b', const ConnectCommand('pause')), isTrue);
    await _until(() => p.a.peer('dev-b')!.lastAckOk == true, 'ack');
    await p.dispose();
  });

  test('caps: sharing default on, toggle off omits caps and refuses', () async {
    final p = await _pair();
    expect(p.a.peer('dev-b')!.caps, containsAll(['library1', 'xfer1']));
    p.bEngine!.setSharing(false);
    await _until(() => p.a.peer('dev-b')!.caps.isEmpty, 'caps omitted');
    await expectLater(
        p.aEngine!.fetchIndex('dev-b'),
        throwsA(isA<ConnectFeatureException>()
            .having((e) => e.code, 'code', 'not_shared')));
    await p.dispose();
  });

  test('browse: snapshot paging, search, sources, no paths, frame cap',
      () async {
    final p = await _pair();
    for (var i = 0; i < 120; i++) {
      p.bHost.library.add(await _track(
          p.dir, 't$i', i < 3 ? 'Kulthum $i' : 'Song $i',
          size: 1024, seed: i, favorite: i.isEven, writeFile: false));
    }
    p.bHost.playlistRows.add(const ConnectLocalPlaylist(
        id: 'pl1', name: 'Tonight', trackIds: ['t5', 't2', 'gone', 't9']));
    p.bHost.queue = [p.bHost.library[4], p.bHost.library[4]];

    final index = await p.aEngine!.fetchIndex('dev-b');
    expect(index.total, 120);
    expect(index.favorites, 60);
    expect(index.playlists.single.name, 'Tonight');
    expect(index.queueLength, 2);

    final page0 = await p.aEngine!.fetchPage('dev-b');
    expect(page0.tracks.length, 50);
    expect(page0.pages, 3);
    // Library changes mid-browse: the snapshot must not shift.
    p.bHost.library.insert(
        0, await _track(p.dir, 'new', 'New', size: 1024, writeFile: false));
    final page1 =
        await p.aEngine!.fetchPage('dev-b', page: 1, snapshot: page0.snapshot);
    expect(page1.total, 120);
    expect(page1.tracks.first.id, 't50');
    final page2 =
        await p.aEngine!.fetchPage('dev-b', page: 2, snapshot: page0.snapshot);
    expect(page2.tracks.length, 20);

    final search = await p.aEngine!.fetchPage('dev-b', query: 'kulthum');
    expect(search.total, 3);
    final favorites = await p.aEngine!.fetchPage('dev-b', source: 'favorites');
    expect(favorites.total, 60);
    final playlist = await p.aEngine!
        .fetchPage('dev-b', source: 'playlist', playlistId: 'pl1');
    expect([for (final t in playlist.tracks) t.id], ['t5', 't2', 't9']);
    final queue = await p.aEngine!.fetchPage('dev-b', source: 'queue');
    expect(queue.total, 2); // repeats kept

    // Metadata only on the wire, and every frame inside the cap.
    for (final body in p.bTap!.bodiesOf('lib.list.result')) {
      final encoded = jsonEncode(body);
      for (final banned in [
        'localFilePath',
        'artworkPath',
        'artworkUrl',
        'telegram',
        p.dir.path,
        'playCount',
      ]) {
        expect(encoded, isNot(contains(banned)), reason: banned);
      }
    }
    for (final line in [...p.aTap!.sentLines, ...p.bTap!.sentLines]) {
      expect(utf8.encode(line).length, lessThanOrEqualTo(connectMaxFrameBytes));
    }
    await p.dispose();
  });

  test('browse: pathological Arabic metadata still fits one frame', () async {
    final p = await _pair();
    for (var i = 0; i < 50; i++) {
      p.bHost.library.add(await _track(p.dir, 'a$i', 'أم كلثوم ' * 80,
          size: 1024, seed: i, artist: 'فنان ' * 80, writeFile: false));
    }
    final page = await p.aEngine!.fetchPage('dev-b');
    expect(page.tracks.length, 50);
    for (final line in p.bTap!.sentLines) {
      expect(utf8.encode(line).length, lessThanOrEqualTo(connectMaxFrameBytes));
    }
    await p.dispose();
  });

  test('browse rate limit: burst gets rate_limited, session survives',
      () async {
    final p = await _pair();
    var limited = 0;
    for (var i = 0; i < 15; i++) {
      try {
        await p.aEngine!.fetchIndex('dev-b');
      } on ConnectFeatureException catch (e) {
        if (e.code == 'rate_limited') limited++;
      }
    }
    expect(limited, greaterThan(0));
    expect(p.a.peer('dev-b'), isNotNull);
    await p.dispose();
  });

  test('play-on-other: contexts, queue repeat, gone, missing, injection',
      () async {
    final p = await _pair();
    final a = await _track(p.dir, 'a', 'A', seed: 1);
    final b = await _track(p.dir, 'b', 'B', seed: 2);
    final c = await _track(p.dir, 'c', 'C', seed: 3);
    final missing = await _track(p.dir, 'm', 'M', seed: 4, writeFile: false);
    p.bHost.library.addAll([a, b, c, missing]);
    p.bHost.playlistRows.add(const ConnectLocalPlaylist(
        id: 'pl', name: 'Tonight', trackIds: ['c', 'a']));
    p.bHost.queue = [a, b, a];

    await p.aEngine!
        .playOnPeer('dev-b', _remote(a), source: 'playlist', playlistId: 'pl');
    expect(p.bHost.played!.ids, ['c', 'a']);
    expect(p.bHost.played!.index, 1);
    expect(p.bHost.played!.label, 'Tonight');

    await p.aEngine!
        .playOnPeer('dev-b', _remote(a), source: 'queue', queueIndex: 2);
    expect(p.bHost.played!.index, 2);

    await p.aEngine!.queueOnPeer('dev-b', _remote(c), next: true);
    expect(p.bHost.queued, [('c', true)]);

    await expectLater(
        p.aEngine!.playOnPeer(
            'dev-b', const ConnectRemoteTrack(id: '../../etc', title: 'x')),
        throwsA(isA<ConnectFeatureException>()
            .having((e) => e.code, 'code', 'gone')));
    await expectLater(
        p.aEngine!.playOnPeer('dev-b', _remote(missing)),
        throwsA(isA<ConnectFeatureException>()
            .having((e) => e.code, 'code', 'missing_file')));
    await p.dispose();
  });

  test('transfer: byte-identical, ack window, chunk/frame sizes, control live',
      () async {
    final p = await _pair();
    const size = 2 * 1024 * 1024 + 12345; // not a chunk multiple
    final song = await _track(p.dir, 'song', 'Enta Omri', size: size, seed: 9);
    p.bHost.library.add(song);
    p.events.clear();
    final pull = p.aEngine!.pull('dev-b', _remote(song));
    // A pause command still executes during the transfer.
    await _until(() => p.aEngine!.transferFor('dev-b') != null, 'running');
    expect(p.a.sendCommand('dev-b', const ConnectCommand('pause')), isTrue);
    final outcome = await pull;
    expect(outcome.code, 'imported');
    expect(p.aHost.imported['song'], _bytes(size, 9));
    expect(p.a.peer('dev-b')!.lastAckOk, isTrue);

    var chunks = 0;
    var acks = 0;
    var maxInFlight = 0;
    for (final e in p.events) {
      if (e == 'xfer.chunk') chunks++;
      if (e == 'xfer.ack') acks++;
      if (chunks - acks > maxInFlight) maxInFlight = chunks - acks;
    }
    expect(chunks, (size + connectChunkBytes - 1) ~/ connectChunkBytes);
    expect(maxInFlight, lessThanOrEqualTo(connectAckWindowChunks));
    for (final line in [...p.aTap!.sentLines, ...p.bTap!.sentLines]) {
      expect(utf8.encode(line).length, lessThanOrEqualTo(connectMaxFrameBytes));
    }
    for (final body in p.bTap!.bodiesOf('xfer.chunk')) {
      expect(base64Decode(body['data'] as String).length,
          lessThanOrEqualTo(connectChunkBytes));
    }
    await p.dispose();
  });

  test('transfer: dedup before bytes, empty SHA hashed, batch, large confirm',
      () async {
    final p = await _pair();
    final have = await _track(p.dir, 'have', 'Have', size: 50000, seed: 1);
    final legacy = await _track(p.dir, 'legacy', 'Legacy',
        size: 60000, seed: 2, emptySha: true);
    final two = await _track(p.dir, 'two', 'Two', size: 30000, seed: 3);
    p.bHost.library.addAll([have, legacy, two]);
    p.aHost.knownShas.add(have.sha256);

    p.events.clear();
    final dup = await p.aEngine!.pull('dev-b', _remote(have));
    expect(dup.code, 'duplicate');
    expect(p.events, isNot(contains('xfer.chunk')));

    final outcomes =
        await p.aEngine!.pullMany('dev-b', [_remote(legacy), _remote(two)]);
    expect([for (final o in outcomes) o.code], ['imported', 'imported']);
    expect(p.aHost.imported['legacy'], _bytes(60000, 2));

    final big = _remote(two).copyWith(fileSizeBytes: 200 * 1024 * 1024);
    expect((await p.aEngine!.pull('dev-b', big)).code, 'needs_confirmation');
    await p.dispose();
  });

  test('transfer: disconnect keeps .part, re-tap resumes byte-identical',
      () async {
    final p = await _pair();
    const size = 1024 * 1024;
    final song = await _track(p.dir, 'song', 'Song', size: size, seed: 5);
    p.bHost.library.add(song);
    p.bTap!.chunkDelay = const Duration(milliseconds: 15);
    final pull = p.aEngine!.pull('dev-b', _remote(song));
    await _until(() => (p.aEngine!.transferFor('dev-b')?.bytesDone ?? 0) > 0,
        'bytes arriving');
    await p.connection!.close();
    expect((await pull).code, 'disconnected');
    final part = File('${p.dir.path}/a-incoming/${song.sha256}.part');
    expect(await part.exists(), isTrue);
    final partial = await part.length();
    expect(partial, greaterThan(0));
    expect(partial, lessThan(size));

    await _until(() => p.a.peers.isEmpty && p.b.peers.isEmpty, 'both dropped');
    await p.server!.close();
    await p.link(); // fresh taps, no delay
    final outcome = await p.aEngine!.pull('dev-b', _remote(song));
    expect(outcome.code, 'imported');
    expect(p.aHost.imported['song'], _bytes(size, 5));
    final offsets = [
      for (final b in p.bTap!.bodiesOf('xfer.chunk')) b['offset'] as int
    ];
    expect(offsets.first, partial); // resumed, not restarted
    await p.dispose();
  });

  test('transfer: corrupt part fails SHA, nothing imported, part deleted',
      () async {
    final p = await _pair();
    final song = await _track(p.dir, 'song', 'Song', size: 100000, seed: 6);
    p.bHost.library.add(song);
    final incoming = Directory('${p.dir.path}/a-incoming');
    await incoming.create(recursive: true);
    await File('${incoming.path}/${song.sha256}.part')
        .writeAsBytes(_bytes(40000, 99)); // wrong bytes
    await File('${incoming.path}/${song.sha256}.json')
        .writeAsString(jsonEncode({'size': 100000, 'sha256': song.sha256}));
    final outcome = await p.aEngine!.pull('dev-b', _remote(song));
    expect(outcome.code, 'hash_mismatch');
    expect(p.aHost.imported, isEmpty);
    expect(
        await File('${incoming.path}/${song.sha256}.part').exists(), isFalse);
    // Session survives a failed transfer.
    expect(p.a.sendCommand('dev-b', const ConnectCommand('play')), isTrue);
    await p.dispose();
  });

  test('transfer: cancel stops it and deletes the partial; invalid audio',
      () async {
    final p = await _pair();
    final song =
        await _track(p.dir, 'song', 'Song', size: 1024 * 1024, seed: 8);
    final bad = await _track(p.dir, 'bad', 'BAD file', size: 30000, seed: 10);
    p.bHost.library.addAll([song, bad]);
    p.bTap!.chunkDelay = const Duration(milliseconds: 15);
    final pull = p.aEngine!.pull('dev-b', _remote(song));
    await _until(() => (p.aEngine!.transferFor('dev-b')?.bytesDone ?? 0) > 0,
        'bytes arriving');
    await p.aEngine!.cancelTransfer('dev-b');
    expect((await pull).code, 'cancelled');
    expect(await File('${p.dir.path}/a-incoming/${song.sha256}.part').exists(),
        isFalse);
    p.bTap!.chunkDelay = Duration.zero;
    await _until(
        () => p.bEngine!.transferFor('dev-a') == null, 'sender stopped');
    expect(
        (await p.aEngine!.pull('dev-b', _remote(bad))).code, 'invalid_audio');
    expect(p.aHost.imported, isEmpty);
    await p.dispose();
  });

  test('push: explicit consent, decline, then accept; oversize refused',
      () async {
    final p = await _pair();
    final song = await _track(p.dir, 'mine', 'Mine', size: 200000, seed: 11);
    p.aHost.library.add(song);

    var push = p.aEngine!.push('dev-b', 'mine');
    await _until(() => p.bEngine!.pendingOffer != null, 'offer shown');
    expect(p.bEngine!.pendingOffer!.track.title, 'Mine');
    expect(p.events, isNot(contains('xfer.chunk'))); // nothing before consent
    p.bEngine!.declinePendingOffer();
    expect((await push).code, 'declined');

    push = p.aEngine!.push('dev-b', 'mine');
    await _until(() => p.bEngine!.pendingOffer != null, 'offer again');
    final received = p.bEngine!.acceptPendingOffer();
    expect((await received).code, 'imported');
    expect((await push).code, 'imported');
    expect(p.bHost.imported['mine'], _bytes(200000, 11));

    // A declared 2 GB offer is refused without a prompt.
    p.a.sendTo('dev-b', 'xfer.offer', {
      'xferId': 'huge',
      'track': _remote(song).toJson(),
      'size': 2 * 1024 * 1024 * 1024,
      'sha256': '0' * 64,
    });
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(p.bEngine!.pendingOffer, isNull);
    await p.dispose();
  });

  test('push: unanswered offer times out, never silently accepted', () async {
    final p = await _pair(offerTimeout: const Duration(milliseconds: 250));
    p.aHost.library.add(await _track(p.dir, 'mine', 'Mine', size: 50000));
    final outcome = await p.aEngine!.push('dev-b', 'mine');
    expect(outcome.code, 'timeout');
    expect(p.bHost.imported, isEmpty);
    expect(p.events, isNot(contains('xfer.chunk')));
    await p.dispose();
  });

  test('send-side frame guard: oversize dropped, sequence intact', () async {
    final p = await _pair();
    expect(p.connection!.send('presence', {'name': 'x' * 100000}), isFalse);
    expect(p.a.sendCommand('dev-b', const ConnectCommand('pause')), isTrue);
    await _until(() => p.a.peer('dev-b')!.lastAckOk == true,
        'next frame still in sequence');
    await p.dispose();
  });
}
