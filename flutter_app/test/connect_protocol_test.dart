// Real two-node proof over loopback TCP: actual sockets, actual
// handshake/MAC/sequence code. Only the audio handler is replaced by a
// tiny state holder (the node reaches it through callbacks by design).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:btmu/features/connect/connect_node.dart';
import 'package:btmu/features/connect/connect_protocol.dart';
import 'package:btmu/features/connect/connect_transport.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = 'BT-TEST-TEST-TEST-TEST-TEST';

class _Player {
  bool playing = true;
  int positionMs = 30000;
  double boost = 1.0;
  final List<ConnectCommand> received = [];

  ConnectPlaybackState state() => ConnectPlaybackState(
        playing: playing,
        title: 'Midnight',
        artist: 'Someone',
        durationMs: 200000,
        positionMs: positionMs,
        positionAtMs: DateTime.now().millisecondsSinceEpoch,
        boost: boost,
        index: 0,
        queueLength: 3,
      );

  Future<bool> execute(ConnectCommand c) async {
    received.add(c);
    switch (c.name) {
      case 'pause':
        playing = false;
      case 'play':
        playing = true;
      case 'seek':
        positionMs = c.seekMs ?? positionMs;
      case 'boost':
        boost = c.boost ?? boost;
    }
    return true;
  }
}

/// Records (and can corrupt) outgoing frames so replay/tamper are tested
/// against the real wire bytes, not a reimplementation.
class _Tap implements ConnectChannel {
  _Tap(this.inner);
  final ConnectChannel inner;
  final List<String> sentLines = [];
  bool corruptNextAuthenticated = false;

  @override
  Stream<List<int>> get incoming => inner.incoming;

  @override
  void add(List<int> bytes) {
    var line = utf8.decode(bytes);
    sentLines.add(line.trim());
    if (corruptNextAuthenticated && line.contains('"mac"')) {
      corruptNextAuthenticated = false;
      final frame = (jsonDecode(line) as Map).cast<String, Object?>();
      final data = frame['data'] as String;
      frame['data'] = (data[0] == 'A' ? 'B' : 'A') + data.substring(1);
      line = '${jsonEncode(frame)}\n';
    }
    inner.add(utf8.encode(line));
  }

  void injectRaw(String line) => inner.add(utf8.encode('$line\n'));

  @override
  Future<void> close() => inner.close();
}

ConnectNode _node(String deviceId, String name, _Player player,
        {String id = _id}) =>
    ConnectNode(
      deviceId: deviceId,
      connectId: id,
      deviceName: name,
      platform: 'test',
      stateProvider: player.state,
      onCommand: player.execute,
      heartbeatInterval: const Duration(hours: 1),
      deadAfter: const Duration(hours: 1),
    );

Future<void> _until(bool Function() ok, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!ok()) {
    if (DateTime.now().isAfter(deadline)) fail('timed out: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Listens for [responder] on loopback and dials it from [initiator].
Future<({ServerSocket server, _Tap tap, ConnectConnection connection})> _link(
    ConnectNode initiator, ConnectNode responder) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((s) => responder.attachResponder(SocketConnectChannel(s)));
  final socket =
      await Socket.connect(InternetAddress.loopbackIPv4, server.port);
  final tap = _Tap(SocketConnectChannel(socket));
  final connection = initiator.attachInitiator(tap);
  return (server: server, tap: tap, connection: connection);
}

void main() {
  test('mutual auth, presence and state over real TCP; no metadata pre-auth',
      () async {
    final a = _node('dev-a', 'Android', _Player());
    final bPlayer = _Player();
    final b = _node('dev-b', 'iPhone', bPlayer);
    final link = await _link(a, b);
    await _until(() => a.peer('dev-b')?.state != null, 'a sees b state');
    await _until(() => b.peer('dev-a') != null, 'b sees a');
    expect(a.peer('dev-b')!.name, 'iPhone');
    expect(a.peer('dev-b')!.state!.title, 'Midnight');
    expect(a.peer('dev-b')!.state!.playing, isTrue);
    // Handshake frames (hello/proof) carry no name, title or ID.
    final handshake = link.tap.sentLines
        .where((l) => l.contains('"hello"') || l.contains('"proof"'))
        .join();
    expect(handshake, isNot(contains('Android')));
    expect(handshake, isNot(contains('Midnight')));
    expect(handshake, isNot(contains(_id)));
    await link.server.close();
    await a.close();
    await b.close();
  });

  test('wrong ID fails authentication, no peer on either side', () async {
    final a =
        _node('dev-a', 'Android', _Player(), id: 'BT-WR0N-GWR0-NGWR-0NGW-R0NG');
    final b = _node('dev-b', 'iPhone', _Player());
    final link = await _link(a, b);
    expect(await link.connection.done, contains('authentication'));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(a.peers, isEmpty);
    expect(b.peers, isEmpty);
    await link.server.close();
    await a.close();
    await b.close();
  });

  test('command executes, ack and fresh state come back; absent dropped',
      () async {
    final a = _node('dev-a', 'Android', _Player());
    final bPlayer = _Player();
    final b = _node('dev-b', 'iPhone', bPlayer);
    final link = await _link(a, b);
    await _until(() => a.peer('dev-b')?.state != null, 'connected');

    expect(a.sendCommand('dev-b', const ConnectCommand('pause')), isTrue);
    await _until(() => a.peer('dev-b')!.lastAckOk == true, 'ack');
    await _until(
        () => a.peer('dev-b')!.state!.playing == false, 'paused state');

    expect(a.sendCommand('dev-b', const ConnectCommand('boost', boost: 9.0)),
        isTrue);
    await _until(
        () => bPlayer.received.any((c) => c.name == 'boost'), 'boost received');
    // Clamped in the protocol, before it can reach a handler.
    expect(bPlayer.boost, 3.0);

    expect(a.sendCommand('dev-nobody', const ConnectCommand('play')), isFalse);
    await link.server.close();
    await a.close();
    await b.close();
  });

  test('replayed frame is rejected and ends the session', () async {
    final a = _node('dev-a', 'Android', _Player());
    final b = _node('dev-b', 'iPhone', _Player());
    final link = await _link(a, b);
    await _until(() => a.peer('dev-b')?.state != null, 'connected');
    a.sendCommand('dev-b', const ConnectCommand('pause'));
    await _until(() => a.peer('dev-b')!.lastAckOk == true, 'ack');
    final commandFrame =
        link.tap.sentLines.lastWhere((l) => l.contains('"command"'));
    link.tap.injectRaw(commandFrame); // exact replay of valid wire bytes
    await _until(() => b.peers.isEmpty, 'b drops the replaying session');
    await link.server.close();
    await a.close();
    await b.close();
  });

  test('tampered frame fails the MAC and ends the session', () async {
    final a = _node('dev-a', 'Android', _Player());
    final bPlayer = _Player();
    final b = _node('dev-b', 'iPhone', bPlayer);
    final link = await _link(a, b);
    await _until(() => a.peer('dev-b')?.state != null, 'connected');
    link.tap.corruptNextAuthenticated = true;
    a.sendCommand('dev-b', const ConnectCommand('pause'));
    await _until(() => b.peers.isEmpty, 'b drops the tampered session');
    expect(bPlayer.received, isEmpty);
    expect(bPlayer.playing, isTrue);
    await link.server.close();
    await a.close();
    await b.close();
  });

  test('three devices: one node lists and controls two peers', () async {
    final a = _node('dev-a', 'Android', _Player());
    final b = _node('dev-b', 'iPhone', _Player());
    final cPlayer = _Player();
    final c = _node('dev-c', 'Tablet', cPlayer);
    final l1 = await _link(a, b);
    final l2 = await _link(a, c);
    await _until(() => a.peers.length == 2, 'two peers');
    expect(a.sendCommand('dev-c', const ConnectCommand('pause')), isTrue);
    await _until(() => !cPlayer.playing, 'c paused');
    await l1.server.close();
    await l2.server.close();
    await a.close();
    await b.close();
    await c.close();
  });

  test('state extrapolation clamps to duration', () {
    const s = ConnectPlaybackState(
        playing: true, durationMs: 100000, positionMs: 99000);
    expect(s.extrapolatedPositionMs(500), 99500);
    expect(s.extrapolatedPositionMs(60000), 100000);
    const paused = ConnectPlaybackState(durationMs: 100000, positionMs: 5);
    expect(paused.extrapolatedPositionMs(60000), 5);
  });
}
