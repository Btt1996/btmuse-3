// Btmus Connect protocol v1 — pure Dart (no Flutter, no plugins, no
// dart:io). Spec: 3.1-p2p-architecture-2026-12-15.md section 6.
//
// Transport seam: everything here talks to a [ConnectChannel] (ordered
// bytes in, bytes out). 3.1 plugs in a direct TCP socket
// (connect_transport.dart). A future internet transport (e.g. a WebRTC
// data channel, spike-gated) implements the same three members and the
// handshake/frames below run unchanged inside it.
//
// Security, honestly: mutual HMAC-SHA256 challenge-response from the
// permanent Connect ID, then every frame MAC'd with a session key and a
// strict per-direction sequence, so injection, replay and tampering by
// another LAN device fail and close the connection. Payloads are
// authenticated PLAINTEXT (base64 in the frame only so the MAC covers
// exact bytes — it is not encryption): a LAN sniffer can see track
// titles and commands. The ID itself never goes on the wire, is never
// advertised and is never logged. No metadata is sent before mutual
// authentication completes.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Ordered byte channel between two peers. The only thing a transport
/// (TCP now, maybe a direct data channel later) has to provide.
abstract interface class ConnectChannel {
  Stream<List<int>> get incoming;
  void add(List<int> bytes);
  Future<void> close();
}

const int connectProtocolVersion = 1;
const int connectMaxFrameBytes = 64 * 1024;

/// Domain-separated key from the permanent ID: SHA-256("btmus-connect-v1\0"
/// + ID). The ID is trimmed only, otherwise exact (case matters).
List<int> connectKeyFromId(String connectId) => sha256
    .convert(utf8.encode('btmus-connect-v1\x00${connectId.trim()}'))
    .bytes;

List<int> _hmac(List<int> key, String message) =>
    Hmac(sha256, key).convert(utf8.encode(message)).bytes;

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

String _randomBase64(int bytes, Random random) =>
    base64Encode(List<int>.generate(bytes, (_) => random.nextInt(256)));

/// One authenticated message: [type] is presence/state/command/ack.
class ConnectMessage {
  const ConnectMessage(this.type, this.body);
  final String type;
  final Map<String, Object?> body;
}

/// Playback state a peer publishes. 3.2 library/transfer messages are
/// additive authenticated types on this same v1 channel (see
/// connect_library_engine.dart); local file paths still never cross it.
class ConnectPlaybackState {
  const ConnectPlaybackState({
    this.playing = false,
    this.title,
    this.artist,
    this.durationMs = 0,
    this.positionMs = 0,
    this.positionAtMs = 0,
    this.shuffle = false,
    this.repeat = 'none',
    this.boost = 1.0,
    this.volume = 1.0,
    this.index = -1,
    this.queueLength = 0,
  });

  final bool playing;
  final String? title;
  final String? artist;
  final int durationMs;
  final int positionMs;

  /// Sender wall clock (epoch ms) when [positionMs] was sampled. Only
  /// differences on the receiving clock are used (see [receivedAtMs]
  /// handling in the node), so phone clock skew does not shift position.
  final int positionAtMs;
  final bool shuffle;

  /// none | all | one
  final String repeat;

  /// Btmus software Boost multiplier, 1.0–3.0. Never hardware volume.
  final double boost;

  /// 4.2 (item 2): plain playback volume 0.0..1.0 (remote volume).
  final double volume;
  final int index;
  final int queueLength;

  bool get hasTrack => title != null && title!.isNotEmpty;

  /// Position extrapolated [elapsedMs] after this state was received.
  int extrapolatedPositionMs(int elapsedMs) {
    var pos = positionMs + (playing ? elapsedMs : 0);
    if (pos < 0) pos = 0;
    if (durationMs > 0 && pos > durationMs) pos = durationMs;
    return pos;
  }

  Map<String, Object?> toJson() => {
        'playing': playing,
        'title': title,
        'artist': artist,
        'durationMs': durationMs,
        'positionMs': positionMs,
        'positionAt': positionAtMs,
        'shuffle': shuffle,
        'repeat': repeat,
        'boost': boost,
        'volume': volume,
        'index': index,
        'queueLength': queueLength,
      };

  factory ConnectPlaybackState.fromJson(Map<String, Object?> j) {
    int asInt(Object? v, [int d = 0]) => v is num ? v.toInt() : d;
    String? asString(Object? v) => v is String && v.isNotEmpty ? v : null;
    final repeat = j['repeat'];
    return ConnectPlaybackState(
      playing: j['playing'] == true,
      title: asString(j['title']),
      artist: asString(j['artist']),
      durationMs: asInt(j['durationMs']).clamp(0, 1 << 40),
      positionMs: asInt(j['positionMs']).clamp(0, 1 << 40),
      positionAtMs: asInt(j['positionAt']),
      shuffle: j['shuffle'] == true,
      repeat: repeat == 'all' || repeat == 'one' ? repeat as String : 'none',
      boost: (j['boost'] is num ? (j['boost'] as num).toDouble() : 1.0).clamp(
        1.0,
        3.0,
      ),
      volume: (j['volume'] is num ? (j['volume'] as num).toDouble() : 1.0)
          .clamp(0.0, 1.0),
      index: asInt(j['index'], -1),
      queueLength: asInt(j['queueLength']).clamp(0, 1000000),
    );
  }
}

/// A remote command. Parsed defensively: unknown commands are rejected,
/// numbers are clamped here and again where they execute.
class ConnectCommand {
  const ConnectCommand(
    this.name, {
    this.cmdId = '',
    this.seekMs,
    this.shuffle,
    this.repeat,
    this.boost,
    this.volume,
    this.trackId,
    this.title,
  });

  /// play | pause | next | previous | seek | shuffle | repeat | boost | volume
  /// | jamSync | jamFix | jamStart
  final String name;
  final String cmdId;
  final int? seekMs;
  final bool? shuffle;
  final String? repeat;
  final double? boost;

  /// 4.2 (item 2): remote VOLUME for Connect. 0.0..1.0 of the peer's own
  /// player volume (the handler's software software multiplier's plain,
  /// non-boost volume). Never touches the peer's hardware volume.
  final double? volume;

  /// 4.2 Jam (item 3): track to play together (jamStart). [title] lets the
  /// peer match the same song in its own library when ids differ.
  final String? trackId;
  final String? title;

  static const Set<String> names = {
    'play',
    'pause',
    'next',
    'previous',
    'seek',
    'shuffle',
    'repeat',
    'boost',
    'volume',
    // 4.2 Jam (item 3): leader asks peers to report position / to seek
    // to a target so the same song stays in sync on 2+ phones.
    'jamSync',
    'jamFix',
    // 4.2 Jam (item 3): leader tells peers to play the SAME track from a
    // position, so the same song starts on 2+ phones at once.
    'jamStart',
  };

  Map<String, Object?> toJson() => {
        'cmd': name,
        'cmdId': cmdId,
        if (seekMs != null) 'seekMs': seekMs,
        if (shuffle != null) 'shuffle': shuffle,
        if (repeat != null) 'repeat': repeat,
        if (boost != null) 'boost': boost,
        if (volume != null) 'volume': volume,
        if (trackId != null) 'trackId': trackId,
        if (title != null) 'title': title,
      };

  static ConnectCommand? fromJson(Map<String, Object?> j) {
    final name = j['cmd'];
    if (name is! String || !names.contains(name)) return null;
    final cmdId = j['cmdId'];
    final repeat = j['repeat'];
    return ConnectCommand(
      name,
      cmdId: cmdId is String ? cmdId.substring(0, min(cmdId.length, 64)) : '',
      seekMs: j['seekMs'] is num
          ? (j['seekMs'] as num).toInt().clamp(0, 1 << 40)
          : null,
      shuffle: j['shuffle'] is bool ? j['shuffle'] as bool : null,
      repeat: repeat == 'none' || repeat == 'all' || repeat == 'one'
          ? repeat as String
          : null,
      boost: j['boost'] is num
          ? (j['boost'] as num).toDouble().clamp(1.0, 3.0)
          : null,
      volume: j['volume'] is num
          ? (j['volume'] as num).toDouble().clamp(0.0, 1.0)
          : null,
      trackId: j['trackId'] is String && (j['trackId'] as String).isNotEmpty
          ? (j['trackId'] as String).substring(
              0, min((j['trackId'] as String).length, 128))
          : null,
      title: j['title'] is String && (j['title'] as String).isNotEmpty
          ? (j['title'] as String).substring(
              0, min((j['title'] as String).length, 300))
          : null,
    );
  }
}

/// One peer connection: handshake, MAC'd frames, heartbeat.
///
/// Handshake (mutual, no ID on the wire, 32-byte nonces):
///   initiator → hello {deviceId, nonce}
///   responder → hello {deviceId, nonce, proof(responder)}
///   initiator → proof {proof(initiator)}
/// Proofs are HMAC-SHA256(K, "btmus-connect-v1|role|1|initiatorId|
/// responderId|initiatorNonce|responderNonce") with distinct role labels
/// (anti-reflection). Failure or timeout closes the channel.
class ConnectConnection {
  ConnectConnection._(
    this._channel, {
    required this.initiatedByMe,
    required String deviceId,
    required String connectId,
    required Duration handshakeTimeout,
    required Duration heartbeatInterval,
    required Duration deadAfter,
    Random? random,
  })  : _deviceId = deviceId,
        _key = connectKeyFromId(connectId),
        _heartbeatInterval = heartbeatInterval,
        _deadAfter = deadAfter,
        _random = random ?? Random.secure() {
    _sub = _channel.incoming.listen(
      _onBytes,
      onError: (_) => _finish('transport error'),
      onDone: () => _finish('transport closed'),
    );
    _handshakeTimer = Timer(
      handshakeTimeout,
      () => _finish('handshake timeout'),
    );
    if (initiatedByMe) {
      _myNonce = _randomBase64(32, _random);
      _sendRaw({
        'v': connectProtocolVersion,
        'type': 'hello',
        'deviceId': _deviceId,
        'nonce': _myNonce,
      });
    }
  }

  factory ConnectConnection.initiate(
    ConnectChannel channel, {
    required String deviceId,
    required String connectId,
    Duration handshakeTimeout = const Duration(seconds: 5),
    Duration heartbeatInterval = const Duration(seconds: 10),
    Duration deadAfter = const Duration(seconds: 30),
    Random? random,
  }) =>
      ConnectConnection._(
        channel,
        initiatedByMe: true,
        deviceId: deviceId,
        connectId: connectId,
        handshakeTimeout: handshakeTimeout,
        heartbeatInterval: heartbeatInterval,
        deadAfter: deadAfter,
        random: random,
      );

  factory ConnectConnection.accept(
    ConnectChannel channel, {
    required String deviceId,
    required String connectId,
    Duration handshakeTimeout = const Duration(seconds: 5),
    Duration heartbeatInterval = const Duration(seconds: 10),
    Duration deadAfter = const Duration(seconds: 30),
    Random? random,
  }) =>
      ConnectConnection._(
        channel,
        initiatedByMe: false,
        deviceId: deviceId,
        connectId: connectId,
        handshakeTimeout: handshakeTimeout,
        heartbeatInterval: heartbeatInterval,
        deadAfter: deadAfter,
        random: random,
      );

  final ConnectChannel _channel;
  final bool initiatedByMe;
  final String _deviceId;
  final List<int> _key;
  final Duration _heartbeatInterval;
  final Duration _deadAfter;
  final Random _random;

  late final StreamSubscription<List<int>> _sub;
  Timer? _handshakeTimer;
  Timer? _heartbeatTimer;
  final List<int> _buffer = [];
  String? _myNonce;
  String? _peerNonce;
  String? _peerDeviceId;
  List<int>? _sessionKey;
  int _sendSeq = 0;
  int _receivedSeq = 0;
  DateTime _lastFrameAt = DateTime.now();
  bool _closed = false;
  String? _closeReason;

  final Completer<String> _authenticated = Completer<String>();
  final Completer<String> _done = Completer<String>();
  final StreamController<ConnectMessage> _messages =
      StreamController<ConnectMessage>.broadcast();

  /// Completes with the peer deviceId once mutual authentication passes;
  /// completes with an error if the connection dies first.
  Future<String> get authenticated => _authenticated.future;

  /// Completes with the close reason when the connection ends.
  Future<String> get done => _done.future;
  Stream<ConnectMessage> get messages => _messages.stream;
  String? get peerDeviceId => _peerDeviceId;
  bool get isAuthenticated => _sessionKey != null && _authenticated.isCompleted;
  bool get isClosed => _closed;
  String? get closeReason => _closeReason;
  DateTime get lastFrameAt => _lastFrameAt;

  String get _initiatorId => initiatedByMe ? _deviceId : _peerDeviceId!;
  String get _responderId => initiatedByMe ? _peerDeviceId! : _deviceId;
  String get _initiatorNonce => initiatedByMe ? _myNonce! : _peerNonce!;
  String get _responderNonce => initiatedByMe ? _peerNonce! : _myNonce!;

  List<int> _proof(String role) => _hmac(
        _key,
        'btmus-connect-v1|$role|$connectProtocolVersion|$_initiatorId|'
        '$_responderId|$_initiatorNonce|$_responderNonce',
      );

  void _deriveSessionKey() {
    _sessionKey = _hmac(
      _key,
      'btmus-connect-session-v1|$_initiatorNonce|$_responderNonce',
    );
  }

  bool _sendRaw(Map<String, Object?> frame) {
    if (_closed) return false;
    final bytes = utf8.encode(jsonEncode(frame));
    // Send-side half of the receive cap: an oversize frame is dropped
    // here, never emitted to kill the peer's session.
    if (bytes.length > connectMaxFrameBytes) return false;
    try {
      _channel.add([...bytes, 0x0A]);
      return true;
    } catch (_) {
      _finish('send failed');
      return false;
    }
  }

  /// Sends an authenticated frame. Returns false (dropped, never queued)
  /// when not authenticated, already closed, or over the 64 KiB frame cap.
  /// A dropped oversize frame does NOT consume a sequence number, so the
  /// strict per-direction sequence stays intact for the next real frame.
  bool send(String type, Map<String, Object?> body) {
    if (_closed || _sessionKey == null) return false;
    final seq = _sendSeq + 1;
    final data = base64Encode(utf8.encode(jsonEncode(body)));
    final dir = initiatedByMe ? 'i' : 'r';
    final sent = _sendRaw({
      'v': connectProtocolVersion,
      'type': type,
      'seq': seq,
      'data': data,
      'mac': base64Encode(
        _hmac(_sessionKey!, 'btmus-connect-frame-v1|$dir|$seq|$type|$data'),
      ),
    });
    if (sent) _sendSeq = seq;
    return sent && !_closed;
  }

  void _onBytes(List<int> bytes) {
    if (_closed) return;
    _buffer.addAll(bytes);
    if (_buffer.length > connectMaxFrameBytes && !_buffer.contains(0x0A)) {
      _finish('frame too large');
      return;
    }
    var nl = _buffer.indexOf(0x0A);
    while (nl >= 0 && !_closed) {
      final line = _buffer.sublist(0, nl);
      _buffer.removeRange(0, nl + 1);
      if (line.length > connectMaxFrameBytes) {
        _finish('frame too large');
        return;
      }
      if (line.isNotEmpty) _onLine(line);
      nl = _buffer.indexOf(0x0A);
    }
  }

  void _onLine(List<int> line) {
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(line));
    } catch (_) {
      _finish('bad frame');
      return;
    }
    if (decoded is! Map) {
      _finish('bad frame');
      return;
    }
    final frame = decoded.cast<String, Object?>();
    if (frame['v'] != connectProtocolVersion) {
      _finish('version mismatch');
      return;
    }
    _lastFrameAt = DateTime.now();
    if (_sessionKey == null || !_authenticated.isCompleted) {
      _onHandshakeFrame(frame);
    } else {
      _onAuthenticatedFrame(frame);
    }
  }

  bool _validId(Object? v) =>
      v is String && v.isNotEmpty && v.length <= 128 && !v.contains('|');
  bool _validNonce(Object? v) {
    if (v is! String) return false;
    try {
      return base64Decode(v).length == 32;
    } catch (_) {
      return false;
    }
  }

  void _onHandshakeFrame(Map<String, Object?> frame) {
    final type = frame['type'];
    if (!initiatedByMe && _peerDeviceId == null) {
      // Responder, expecting the initiator hello.
      if (type != 'hello' ||
          !_validId(frame['deviceId']) ||
          !_validNonce(frame['nonce'])) {
        _finish('bad hello');
        return;
      }
      _peerDeviceId = frame['deviceId'] as String;
      _peerNonce = frame['nonce'] as String;
      if (_peerDeviceId == _deviceId) {
        _finish('self connection');
        return;
      }
      _myNonce = _randomBase64(32, _random);
      _sendRaw({
        'v': connectProtocolVersion,
        'type': 'hello',
        'deviceId': _deviceId,
        'nonce': _myNonce,
        'proof': base64Encode(_proof('responder')),
      });
      return;
    }
    if (initiatedByMe && _peerDeviceId == null) {
      if (type != 'hello' ||
          !_validId(frame['deviceId']) ||
          !_validNonce(frame['nonce']) ||
          frame['proof'] is! String) {
        _finish('bad hello');
        return;
      }
      _peerDeviceId = frame['deviceId'] as String;
      _peerNonce = frame['nonce'] as String;
      if (_peerDeviceId == _deviceId) {
        _finish('self connection');
        return;
      }
      if (!_proofMatches(frame['proof'] as String, 'responder')) {
        _finish('authentication failed');
        return;
      }
      _deriveSessionKey();
      _sendRaw({
        'v': connectProtocolVersion,
        'type': 'proof',
        'proof': base64Encode(_proof('initiator')),
      });
      _completeAuthentication();
      return;
    }
    if (!initiatedByMe && type == 'proof' && frame['proof'] is String) {
      if (!_proofMatches(frame['proof'] as String, 'initiator')) {
        _finish('authentication failed');
        return;
      }
      _deriveSessionKey();
      _completeAuthentication();
      return;
    }
    _finish('unexpected handshake frame');
  }

  bool _proofMatches(String given, String role) {
    try {
      return _constantTimeEquals(base64Decode(given), _proof(role));
    } catch (_) {
      return false;
    }
  }

  void _completeAuthentication() {
    _handshakeTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      if (DateTime.now().difference(_lastFrameAt) > _deadAfter) {
        _finish('peer silent');
      } else {
        send('ping', const {});
      }
    });
    if (!_authenticated.isCompleted) _authenticated.complete(_peerDeviceId);
  }

  void _onAuthenticatedFrame(Map<String, Object?> frame) {
    final type = frame['type'];
    final seq = frame['seq'];
    final data = frame['data'];
    final mac = frame['mac'];
    if (type is! String || seq is! int || data is! String || mac is! String) {
      _finish('bad frame');
      return;
    }
    // Strict per-direction sequence over an ordered channel: anything
    // other than exactly next is a replay or a gap, and ends the session.
    if (seq != _receivedSeq + 1) {
      _finish('sequence rejected');
      return;
    }
    final peerDir = initiatedByMe ? 'r' : 'i';
    final expected = _hmac(
      _sessionKey!,
      'btmus-connect-frame-v1|$peerDir|$seq|$type|$data',
    );
    List<int> given;
    try {
      given = base64Decode(mac);
    } catch (_) {
      _finish('bad mac');
      return;
    }
    if (!_constantTimeEquals(given, expected)) {
      _finish('mac rejected');
      return;
    }
    _receivedSeq = seq;
    if (type == 'ping') {
      send('pong', const {});
      return;
    }
    if (type == 'pong') return;
    final Object? body;
    try {
      body = jsonDecode(utf8.decode(base64Decode(data)));
    } catch (_) {
      _finish('bad payload');
      return;
    }
    if (body is! Map) {
      _finish('bad payload');
      return;
    }
    if (!_messages.isClosed) {
      _messages.add(ConnectMessage(type, body.cast<String, Object?>()));
    }
  }

  Future<void> close() async => _finish('closed');

  void _finish(String reason) {
    if (_closed) return;
    _closed = true;
    _closeReason = reason;
    _handshakeTimer?.cancel();
    _heartbeatTimer?.cancel();
    unawaited(_sub.cancel());
    unawaited(_channel.close().catchError((_) {}));
    if (!_authenticated.isCompleted) {
      _authenticated.completeError(StateError(reason));
    }
    if (!_done.isCompleted) _done.complete(reason);
    unawaited(_messages.close());
  }
}
