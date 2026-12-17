// A Connect peer node — pure Dart (no Flutter, no dart:io, no DB). Owns
// authenticated connections, dedupe, presence/state/command/ack, 3.2
// capability negotiation and request/response plumbing. Transports and
// discovery live outside (connect_service.dart); the audio handler is
// reached only through the two callbacks, and library/transfer through
// a [ConnectNodeExtension], so two real nodes can be tested over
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

  /// Peer app string from presence (e.g. `Btmus 3.1`); empty until the
  /// first presence. Used only to tell "update that phone" apart from
  /// "sharing is off there".
  String app = '';

  /// 3.2 feature caps from presence (`library1`, `xfer1`). A 3.1 peer
  /// sends none, and a 3.2 peer with library sharing off omits them —
  /// either way this node never sends it library/transfer requests.
  Set<String> caps = const {};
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

/// Additive authenticated message types (3.2 library + transfer).
/// Unknown types stay non-fatal with or without an extension, which is
/// what keeps v1 wire-compatible with a 3.1 phone.
abstract interface class ConnectNodeExtension {
  /// Caps to advertise in presence right now (empty when sharing is off).
  List<String> get caps;
  void attach(ConnectNode node);

  /// Called in wire order, one message at a time per connection, so
  /// sequential transfer chunks can never interleave their writes.
  Future<void> handle(ConnectPeer peer, ConnectMessage message);
  void peerDisconnected(String peerId);
  Future<void> close();
}

class ConnectNode {
  ConnectNode({
    required this.deviceId,
    required String connectId,
    required this.deviceName,
    required this.platform,
    required this.stateProvider,
    required this.onCommand,
    this.extension,
    this.appVersion = 'Btmus 4.0',
    this.handshakeTimeout = const Duration(seconds: 5),
    this.heartbeatInterval = const Duration(seconds: 10),
    this.deadAfter = const Duration(seconds: 30),
  }) : _connectId = connectId {
    extension?.attach(this);
  }

  final String deviceId;
  final String _connectId;
  String deviceName;
  final String platform;
  final ConnectPlaybackState Function() stateProvider;

  /// Executes a validated command locally. Return false for a command
  /// that could not run; the ack says so honestly.
  final Future<bool> Function(ConnectCommand command) onCommand;
  final ConnectNodeExtension? extension;
  final String appVersion;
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
  int _reqCounter = 0;
  bool _closed = false;

  /// `peerId|req` → waiter. Every 3.2 request carries a req id and a
  /// timeout, because a peer that ignores unknown types answers with
  /// silence.
  final Map<String, Completer<ConnectMessage>> _pendingRequests = {};
  final Map<ConnectConnection, Future<void>> _extensionChains = {};

  static const Set<String> _responseTypes = {
    'lib.index.result',
    'lib.list.result',
    'lib.play.result',
    'lib.queue.result',
    'lib.error',
    'xfer.meta',
    'xfer.error',
  };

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
  ConnectConnection attachInitiator(
    ConnectChannel channel, {
    void Function(String deviceId)? onAuthenticated,
  }) {
    final c = ConnectConnection.initiate(
      channel,
      deviceId: deviceId,
      connectId: _connectId,
      handshakeTimeout: handshakeTimeout,
      heartbeatInterval: heartbeatInterval,
      deadAfter: deadAfter,
    );
    _track(c, onAuthenticated);
    return c;
  }

  ConnectConnection attachResponder(ConnectChannel channel) {
    final c = ConnectConnection.accept(
      channel,
      deviceId: deviceId,
      connectId: _connectId,
      handshakeTimeout: handshakeTimeout,
      heartbeatInterval: heartbeatInterval,
      deadAfter: deadAfter,
    );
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
    unawaited(
      c.authenticated.then((peerId) {
        _pending.remove(c);
        if (_closed || c.isClosed) return;
        if (!_adopt(c, peerId)) return;
        onAuthenticated?.call(peerId);
        // Only after mutual proof: who we are, then what is playing.
        // Caps ride presence; protocol stays v1, so a 3.1 phone simply
        // ignores the extra field instead of failing to connect.
        c.send('presence', _presenceJson());
        c.send('state', stateProvider().toJson());
        for (final (m, times)
            in _early.remove(c) ?? const <(ConnectMessage, List<DateTime>)>[]) {
          _onMessage(c, m, times);
        }
        _notify();
      }).onError((_, __) {
        _pending.remove(c);
      }),
    );
    unawaited(
      c.done.then((_) {
        _pending.remove(c);
        _early.remove(c);
        final id = c.peerDeviceId;
        _extensionChains.remove(c);
        if (id != null && _peers[id]?.connection == c) {
          _peers.remove(id);
          for (final key in _pendingRequests.keys
              .where((k) => k.startsWith('$id|'))
              .toList()) {
            _pendingRequests
                .remove(key)
                ?.completeError(StateError('unreachable'));
          }
          extension?.peerDisconnected(id);
          _notify();
        }
      }),
    );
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
    ConnectConnection c,
    ConnectMessage m,
    List<DateTime> commandTimes,
  ) {
    final id = c.peerDeviceId;
    final peer = id == null ? null : _peers[id];
    if (peer == null) {
      if (c.isAuthenticated && !c.isClosed) {
        (_early[c] ??= []).add((m, commandTimes));
      }
      return;
    }
    if (peer.connection != c) return;
    if (_responseTypes.contains(m.type)) {
      final req = m.body['req'];
      final waiter = req is String
          ? _pendingRequests.remove('${peer.deviceId}|$req')
          : null;
      if (waiter != null) {
        waiter.complete(m);
        return;
      }
      // A response nobody is waiting for (timed out already): drop it.
      return;
    }
    switch (m.type) {
      case 'presence':
        final name = m.body['name'];
        final platform = m.body['platform'];
        if (name is String && name.trim().isNotEmpty) {
          peer.name = name.trim().substring(0, min(name.trim().length, 40));
        }
        if (platform is String) {
          peer.platform = platform.substring(0, min(platform.length, 40));
        }
        final app = m.body['app'];
        if (app is String) peer.app = app.substring(0, min(app.length, 40));
        final caps = m.body['caps'];
        peer.caps = caps is List
            ? caps
                .whereType<String>()
                .map((v) => v.substring(0, min(v.length, 32)))
                .take(16)
                .toSet()
            : const {};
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
        commandTimes.removeWhere(
          (t) => now.difference(t) > const Duration(seconds: 1),
        );
        if (commandTimes.length >= 30) return;
        commandTimes.add(now);
        final command = ConnectCommand.fromJson(m.body);
        if (command == null) return;
        unawaited(_execute(c, command));
      default:
        // Additive 3.2 types go to the extension, serialized per
        // connection; anything else stays ignored, not fatal.
        final ext = extension;
        if (ext != null) {
          final previous = _extensionChains[c] ?? Future<void>.value();
          _extensionChains[c] =
              previous.then((_) => ext.handle(peer, m)).onError((_, __) {});
        }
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

  Map<String, Object?> _presenceJson() => {
        'name': deviceName,
        'platform': platform,
        'app': appVersion,
        'caps': extension?.caps ?? const <String>[],
      };

  void broadcastPresence() {
    for (final peer in _peers.values) {
      peer.connection.send('presence', _presenceJson());
    }
  }

  /// One authenticated frame to one peer; false when absent/oversize.
  bool sendTo(String peerDeviceId, String type, Map<String, Object?> body) =>
      _peers[peerDeviceId]?.connection.send(type, body) ?? false;

  /// A request with a fresh req id and a hard timeout. Throws
  /// [TimeoutException] on silence and [StateError] when the peer is or
  /// becomes unreachable — callers map those to honest UI wording.
  Future<ConnectMessage> request(
    String peerDeviceId,
    String type,
    Map<String, Object?> body, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final peer = _peers[peerDeviceId];
    if (peer == null) throw StateError('unreachable');
    final req = 'q${++_reqCounter}-${Random.secure().nextInt(1 << 30)}';
    final key = '$peerDeviceId|$req';
    final waiter = Completer<ConnectMessage>();
    _pendingRequests[key] = waiter;
    if (!peer.connection.send(type, {...body, 'req': req})) {
      _pendingRequests.remove(key);
      throw StateError('unreachable');
    }
    try {
      return await waiter.future.timeout(timeout);
    } finally {
      _pendingRequests.remove(key);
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
        : ConnectCommand(
            command.name,
            cmdId: 'c${++_cmdCounter}',
            seekMs: command.seekMs,
            shuffle: command.shuffle,
            repeat: command.repeat,
            boost: command.boost,
          );
    return peer.connection.send('command', withId.toJson());
  }

  Future<void> close() async {
    _closed = true;
    await extension?.close();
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
