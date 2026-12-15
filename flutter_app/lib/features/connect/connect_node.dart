// A Connect peer node — pure Dart. Owns authenticated connections,
// dedupe, presence/state/command/ack. Transports and discovery live
// outside (connect_service.dart); the audio handler is reached only
// through the two callbacks, so two real nodes can be tested over
// loopback TCP with no Flutter and no mocks of the protocol.
import 'dart:async';
import 'dart:math';

import 'connect_protocol.dart';

class ConnectPeer {
  ConnectPeer(this.deviceId, this.connection);
  final String deviceId;
  ConnectConnection connection;
  String name = 'Phone';
  String platform = '';
  ConnectPlaybackState? state;

  /// Local clock when [state] arrived; position extrapolation uses
  /// elapsed local time only, never the sender's clock.
  DateTime? stateReceivedAt;
  String? lastAckCmdId;
  bool? lastAckOk;

  int get positionNowMs {
    final s = state;
    if (s == null) return 0;
    final elapsed = stateReceivedAt == null
        ? 0
        : DateTime.now().difference(stateReceivedAt!).inMilliseconds;
    return s.extrapolatedPositionMs(elapsed);
  }
}

class ConnectNode {
  ConnectNode({
    required this.deviceId,
    required String connectId,
    required this.deviceName,
    required this.platform,
    required this.stateProvider,
    required this.onCommand,
    this.handshakeTimeout = const Duration(seconds: 5),
    this.heartbeatInterval = const Duration(seconds: 10),
    this.deadAfter = const Duration(seconds: 30),
  }) : _connectId = connectId;

  final String deviceId;
  final String _connectId;
  String deviceName;
  final String platform;
  final ConnectPlaybackState Function() stateProvider;

  /// Executes a validated command locally. Return false for a command
  /// that could not run; the ack says so honestly.
  final Future<bool> Function(ConnectCommand command) onCommand;
  final Duration handshakeTimeout;
  final Duration heartbeatInterval;
  final Duration deadAfter;

  final Map<String, ConnectPeer> _peers = {};
  final Set<ConnectConnection> _pending = {};

  /// Messages that arrived in the same TCP chunk as the final handshake
  /// frame, before the async adopt ran. Replayed in order after adopt —
  /// dropping them would lose the peer's first presence/state.
  final Map<ConnectConnection, List<(ConnectMessage, List<DateTime>)>> _early =
      {};
  final StreamController<void> _changes = StreamController<void>.broadcast();
  int _cmdCounter = 0;
  bool _closed = false;

  /// Fires whenever peers, presence, state or acks change.
  Stream<void> get changes => _changes.stream;
  List<ConnectPeer> get peers => List.unmodifiable(_peers.values);
  ConnectPeer? peer(String deviceId) => _peers[deviceId];
  int get pendingCount => _pending.length;

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Attaches a channel this device dialled. [onAuthenticated] lets the
  /// discovery layer remember which advertised instance this peer was.
  ConnectConnection attachInitiator(ConnectChannel channel,
      {void Function(String deviceId)? onAuthenticated}) {
    final c = ConnectConnection.initiate(channel,
        deviceId: deviceId,
        connectId: _connectId,
        handshakeTimeout: handshakeTimeout,
        heartbeatInterval: heartbeatInterval,
        deadAfter: deadAfter);
    _track(c, onAuthenticated);
    return c;
  }

  ConnectConnection attachResponder(ConnectChannel channel) {
    final c = ConnectConnection.accept(channel,
        deviceId: deviceId,
        connectId: _connectId,
        handshakeTimeout: handshakeTimeout,
        heartbeatInterval: heartbeatInterval,
        deadAfter: deadAfter);
    _track(c, null);
    return c;
  }

  void _track(ConnectConnection c, void Function(String)? onAuthenticated) {
    if (_closed) {
      unawaited(c.close());
      return;
    }
    _pending.add(c);
    final commandTimes = <DateTime>[];
    c.messages.listen((m) => _onMessage(c, m, commandTimes));
    unawaited(c.authenticated.then((peerId) {
      _pending.remove(c);
      if (_closed || c.isClosed) return;
      if (!_adopt(c, peerId)) return;
      onAuthenticated?.call(peerId);
      // Only after mutual proof: who we are, then what is playing.
      c.send('presence', {
        'name': deviceName,
        'platform': platform,
        'app': 'Btmus 3.1',
      });
      c.send('state', stateProvider().toJson());
      for (final (m, times)
          in _early.remove(c) ?? const <(ConnectMessage, List<DateTime>)>[]) {
        _onMessage(c, m, times);
      }
      _notify();
    }).onError((_, __) {
      _pending.remove(c);
    }));
    unawaited(c.done.then((_) {
      _pending.remove(c);
      _early.remove(c);
      final id = c.peerDeviceId;
      if (id != null && _peers[id]?.connection == c) {
        _peers.remove(id);
        _notify();
      }
    }));
  }

  /// One connection per deviceId. When both phones dialled each other,
  /// keep deterministically the one initiated by the lexicographically
  /// lower deviceId; a fresh connection in the same direction replaces
  /// the old socket (reconnect).
  bool _adopt(ConnectConnection c, String peerId) {
    final existing = _peers[peerId];
    if (existing == null) {
      _peers[peerId] = ConnectPeer(peerId, c);
      return true;
    }
    if (existing.connection.initiatedByMe == c.initiatedByMe) {
      final old = existing.connection;
      existing.connection = c;
      unawaited(old.close());
      return true;
    }
    final mineIsLower = deviceId.compareTo(peerId) < 0;
    final keepMine = mineIsLower; // keep the connection the lower id dialled
    final newIsKept = c.initiatedByMe == keepMine;
    if (newIsKept) {
      final old = existing.connection;
      existing.connection = c;
      unawaited(old.close());
      return true;
    }
    unawaited(c.close());
    return false;
  }

  void _onMessage(
      ConnectConnection c, ConnectMessage m, List<DateTime> commandTimes) {
    final id = c.peerDeviceId;
    final peer = id == null ? null : _peers[id];
    if (peer == null) {
      if (c.isAuthenticated && !c.isClosed) {
        (_early[c] ??= []).add((m, commandTimes));
      }
      return;
    }
    if (peer.connection != c) return;
    switch (m.type) {
      case 'presence':
        final name = m.body['name'];
        final platform = m.body['platform'];
        if (name is String && name.trim().isNotEmpty) {
          peer.name = name.trim().substring(0, min(name.trim().length, 40));
        }
        if (platform is String) peer.platform = platform;
        _notify();
      case 'state':
        peer.state = ConnectPlaybackState.fromJson(m.body);
        peer.stateReceivedAt = DateTime.now();
        _notify();
      case 'ack':
        peer.lastAckCmdId =
            m.body['cmdId'] is String ? m.body['cmdId'] as String : null;
        peer.lastAckOk = m.body['ok'] == true;
        _notify();
      case 'command':
        // Rate limit: a peer gone wrong must not machine-gun the handler.
        final now = DateTime.now();
        commandTimes
            .removeWhere((t) => now.difference(t) > const Duration(seconds: 1));
        if (commandTimes.length >= 30) return;
        commandTimes.add(now);
        final command = ConnectCommand.fromJson(m.body);
        if (command == null) return;
        unawaited(_execute(c, command));
      default:
        break; // Unknown authenticated types are ignored, not fatal.
    }
  }

  Future<void> _execute(ConnectConnection c, ConnectCommand command) async {
    var ok = false;
    try {
      ok = await onCommand(command);
    } catch (_) {
      ok = false;
    }
    c.send('ack', {'cmdId': command.cmdId, 'ok': ok});
    c.send('state', stateProvider().toJson());
  }

  void broadcastState() {
    if (_peers.isEmpty) return;
    final json = stateProvider().toJson();
    for (final peer in _peers.values) {
      peer.connection.send('state', json);
    }
  }

  void broadcastPresence() {
    for (final peer in _peers.values) {
      peer.connection.send('presence',
          {'name': deviceName, 'platform': platform, 'app': 'Btmus 3.1'});
    }
  }

  /// Sends a command to a connected peer. An absent peer means the
  /// command is dropped here and false is returned — never queued for
  /// surprise playback later.
  bool sendCommand(String peerDeviceId, ConnectCommand command) {
    final peer = _peers[peerDeviceId];
    if (peer == null) return false;
    final withId = command.cmdId.isNotEmpty
        ? command
        : ConnectCommand(command.name,
            cmdId: 'c${++_cmdCounter}',
            seekMs: command.seekMs,
            shuffle: command.shuffle,
            repeat: command.repeat,
            boost: command.boost);
    return peer.connection.send('command', withId.toJson());
  }

  Future<void> close() async {
    _closed = true;
    for (final c in [..._pending]) {
      await c.close();
    }
    for (final peer in [..._peers.values]) {
      await peer.connection.close();
    }
    _peers.clear();
    await _changes.close();
  }
}
