// Btmus Connect service — same-Wi-Fi peer-to-peer, zero server.
//
// Discovery is the official stacks through bonsoir 7.1.5 (source-checked
// 2026-12-15): iOS NWBrowser + DNSServiceRegister (system Bonjour, one
// declared type `_btmus._tcp`, no restricted multicast entitlement),
// Android NSD with the plugin's own WifiManager.MulticastLock (needed on
// Android 11). Then direct TCP (dart:io), IPv4, ephemeral port.
//
// Advertised: a generic random per-launch instance name only. No ID, no
// hash of the ID, no device name, no identifying TXT (bonsoir's default
// generic `lib=bonsoir` attribute stays, because the plugin documents
// non-empty attributes as required — it identifies the library, not the
// phone or the user). Authentication happens after connect; a stranger's
// Btmus on a shared network simply fails it and is backed off.
//
// Off until an ID exists. First discovery should be triggered from the
// visible Connect screen so iOS shows its Local Network prompt in the
// foreground (TN3179: a first background operation is silently denied,
// and the triggering operation may be denied before the user answers —
// hence the retries here).
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/widgets.dart';

import '../../core/services/btt_audio_handler.dart';
import '../../data/models/audio_settings.dart';
import '../../data/models/track.dart';
import '../../data/repositories/library_repository.dart';
import '../../data/repositories/playlist_repository.dart';
import 'connect_identity.dart';
import 'connect_library.dart';
import 'connect_library_engine.dart';
import 'connect_local_host.dart';
import 'connect_node.dart';
import 'connect_protocol.dart';
import 'connect_store.dart';
import 'connect_transport.dart';
import 'jam.dart';

const String connectServiceType = '_btmus._tcp';

class ConnectService extends ChangeNotifier with WidgetsBindingObserver {
  ConnectService(this._handler,
      {required LibraryRepository library,
      required PlaylistRepository playlists,
      ConnectIdentity? identity})
      : _identity = identity ?? ConnectIdentity(SecureConnectStore()),
        _library = library,
        _host = ConnectLocalHost(_handler, library, playlists);

  final BttAudioHandler _handler;
  final LibraryRepository _library;
  final ConnectLocalHost _host;
  final ConnectIdentity _identity;
  final Random _random = Random.secure();

  String? _connectId;
  bool _loaded = false;
  bool _starting = false;
  String? _status;
  String _deviceName = Platform.isIOS ? 'iPhone' : 'Android';

  ConnectNode? _node;
  ConnectLibraryEngine? _engine;
  StreamSubscription<void>? _engineSub;
  bool _shareLibrary = true; // default ON; loaded before the node starts
  ServerSocket? _server;
  BonsoirBroadcast? _broadcast;
  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _discoverySub;
  StreamSubscription<void>? _nodeSub;
  final List<StreamSubscription<Object?>> _handlerSubs = [];
  Timer? _stateTimer;
  Timer? _retryTimer;
  Timer? _rebrowseTimer;
  Timer? _debounce;
  String? _instanceName;
  String _lastSignature = '';
  int _startFailures = 0;

  /// instance name → (next attempt, failures). IPs are never stored as
  /// truth; rediscovery is the reconnect path.
  final Map<String, ({DateTime next, int failures})> _backoff = {};
  final Map<String, String> _instancePeer = {};
  final Set<String> _dialling = {};

  bool get loaded => _loaded;
  bool get configured => _connectId != null;

  /// For the Connect screen's show/copy only. Never log this.
  String? get connectId => _connectId;
  bool get running => _node != null;
  String? get status => _status;
  String get deviceName => _deviceName;
  List<ConnectPeer> get peers => _node?.peers ?? const [];
  ConnectPeer? peer(String deviceId) => _node?.peer(deviceId);

  bool sendCommand(String peerDeviceId, ConnectCommand command) =>
      _node?.sendCommand(peerDeviceId, command) ?? false;

  // ── 3.2 library + transfer (engine exists while the node runs) ──

  bool get shareLibrary => _shareLibrary;
  ConnectPendingOffer? get pendingOffer => _engine?.pendingOffer;
  List<ConnectTransferInfo> get transfers => _engine?.transfers ?? const [];
  ConnectTransferInfo? transferFor(String peerId) =>
      _engine?.transferFor(peerId);

  /// Bumped after a received import; connect_providers listens and
  /// refreshes the library providers.
  int get libraryRevision => _engine?.libraryRevision ?? 0;

  ConnectLibraryEngine get _requireEngine {
    final engine = _engine;
    if (engine == null) {
      throw const ConnectFeatureException(
          'unreachable', 'Connect is not running on this phone yet.');
    }
    return engine;
  }

  Future<ConnectLibraryIndex> fetchIndex(String peerId) =>
      _requireEngine.fetchIndex(peerId);

  Future<ConnectLibraryPage> fetchPage(String peerId,
          {String source = 'library',
          String? playlistId,
          String query = '',
          int page = 0,
          String? snapshot}) =>
      _requireEngine.fetchPage(peerId,
          source: source,
          playlistId: playlistId,
          query: query,
          page: page,
          snapshot: snapshot);

  Future<void> playOnPeer(String peerId, ConnectRemoteTrack track,
          {String source = 'library',
          String? playlistId,
          String query = '',
          int? queueIndex}) =>
      _requireEngine.playOnPeer(peerId, track,
          source: source,
          playlistId: playlistId,
          query: query,
          queueIndex: queueIndex);

  Future<void> queueOnPeer(String peerId, ConnectRemoteTrack track,
          {required bool next}) =>
      _requireEngine.queueOnPeer(peerId, track, next: next);

  Future<List<ConnectTransferOutcome>> pullMany(
          String peerId, List<ConnectRemoteTrack> tracks,
          {bool confirmedLarge = false}) =>
      _requireEngine.pullMany(peerId, tracks, confirmedLarge: confirmedLarge);

  Future<ConnectTransferOutcome> pushTrack(String peerId, String trackId) =>
      _requireEngine.push(peerId, trackId);

  Future<void> cancelTransfer(String peerId) async {
    await _engine?.cancelTransfer(peerId);
  }

  Future<ConnectTransferOutcome> acceptPendingOffer() =>
      _requireEngine.acceptPendingOffer();

  void declinePendingOffer() => _engine?.declinePendingOffer();

  /// This phone's tracks, for "Send from this phone".
  Future<List<ConnectLocalTrack>> localTracks({String query = ''}) =>
      _host.tracks(query: query);

  /// Hashes already here, for the browse badge.
  Future<Set<String>> localSha256s() async => {
        for (final t in await _host.tracks())
          if (t.sha256.isNotEmpty) t.sha256,
      };

  Future<void> setShareLibrary(bool value) async {
    _shareLibrary = value;
    await _identity.saveShareLibrary(value);
    _engine?.setSharing(value); // re-advertises caps immediately
    notifyListeners();
  }

  /// Guarded startup: no-op without a saved ID, safe to call repeatedly
  /// (after first frame, on resume, from the Connect screen).
  Future<void> startIfConfigured() async {
    if (_starting || _node != null) return;
    _starting = true;
    try {
      _connectId = await _identity.loadId();
      _deviceName = await _identity.deviceName() ??
          (Platform.isIOS ? 'iPhone' : 'Android');
      _shareLibrary = await _identity.shareLibrary();
      _loaded = true;
      notifyListeners();
      final id = _connectId;
      if (id == null) return;
      await _start(id);
      _startFailures = 0;
      _status = null;
    } catch (_) {
      // Local Network denial, no Wi-Fi, plugin failure: stay honest and
      // retry with backoff — TN3179's deny-the-triggering-operation case
      // is exactly a retry-then-works situation.
      await _teardownNetwork();
      _status = 'Connect could not start on this network yet. '
          'Check Wi-Fi and the Local Network permission, then try again.';
      _scheduleRetry();
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    final seconds = min(30, 2 << min(_startFailures++, 4));
    _retryTimer = Timer(Duration(seconds: seconds), () {
      unawaited(startIfConfigured());
    });
  }

  Future<void> _start(String id) async {
    final deviceId = await _identity.deviceId();
    final engine = ConnectLibraryEngine(
      host: _host,
      stagingDirectory: connectStagingDirectory,
      sharing: _shareLibrary,
    );
    _engine = engine;
    _engineSub = engine.changes.listen((_) => notifyListeners());
    final node = ConnectNode(
      deviceId: deviceId,
      connectId: id,
      deviceName: _deviceName,
      platform: Platform.isIOS ? 'iOS' : 'Android',
      stateProvider: _localState,
      onCommand: _execute,
      extension: engine,
    );
    _node = node;
    _nodeSub = node.changes.listen((_) => notifyListeners());

    // Both phones listen. IPv4 only in 3.1, ephemeral port.
    final server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
    _server = server;
    server.listen((socket) {
      if (_node != node || node.pendingCount >= 8) {
        socket.destroy();
        return;
      }
      node.attachResponder(SocketConnectChannel(socket));
    }, onError: (_) {});

    _instanceName =
        'btmus-${List.generate(8, (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[_random.nextInt(31)]).join()}';
    final broadcast = BonsoirBroadcast(
      printLogs: false,
      service: BonsoirService(
        name: _instanceName!,
        type: connectServiceType,
        port: server.port,
      ),
    );
    _broadcast = broadcast;
    await broadcast.initialize();
    await broadcast.start();
    await _startDiscovery();

    WidgetsBinding.instance.addObserver(this);
    _handlerSubs.addAll([
      _handler.playbackState.listen((_) => _stateMaybeChanged()),
      _handler.currentTrackStream.listen((_) => _stateMaybeChanged()),
      _handler.settingsStream.listen((_) => _stateMaybeChanged()),
    ]);
    // State on change (above) + every ~2 s while playing; the controller
    // extrapolates between updates.
    _stateTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_handler.playbackState.value.playing) _node?.broadcastState();
    });
    // A quiet re-browse while unconnected: covers the iOS prompt having
    // denied the first browse, router/IP changes and stale records.
    _rebrowseTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_node != null && peers.isEmpty) unawaited(_restartDiscovery());
    });
  }

  Future<void> _startDiscovery() async {
    final discovery =
        BonsoirDiscovery(type: connectServiceType, printLogs: false);
    _discovery = discovery;
    await discovery.initialize();
    _discoverySub = discovery.eventStream?.listen((event) {
      switch (event) {
        case BonsoirDiscoveryServiceFoundEvent(:final service):
          if (service.name != _instanceName) {
            // resolveService is FutureOr<void> in bonsoir 7.1.5.
            unawaited(Future<void>.sync(
                    () => discovery.serviceResolver.resolveService(service))
                .onError((_, __) {}));
          }
        case BonsoirDiscoveryServiceResolvedEvent(:final service):
          _maybeDial(service);
        case BonsoirDiscoveryServiceUpdatedEvent(:final service):
          _maybeDial(service);
        default:
          break;
      }
    }, onError: (_) {});
    await discovery.start();
  }

  Future<void> _restartDiscovery() async {
    try {
      await _discoverySub?.cancel();
      await _discovery?.stop();
      if (_node != null) await _startDiscovery();
    } catch (_) {
      // Next rebrowse tick or a manual search tries again.
    }
  }

  /// Manual "search again" from the Connect screen (also the foreground
  /// retry after the iOS Local Network alert).
  Future<void> searchAgain() async {
    _backoff.clear();
    if (_node == null) {
      await startIfConfigured();
    } else {
      await _restartDiscovery();
    }
    notifyListeners();
  }

  void _maybeDial(BonsoirService service) {
    final node = _node;
    if (node == null || service.name == _instanceName) return;
    final knownPeer = _instancePeer[service.name];
    if (knownPeer != null && node.peer(knownPeer) != null) return;
    if (_dialling.contains(service.name) || node.pendingCount >= 4) return;
    final backoff = _backoff[service.name];
    if (backoff != null && DateTime.now().isBefore(backoff.next)) return;
    // IPv4 only in 3.1; bonsoir may also report IPv6 addresses.
    final ipv4 = service.hostAddresses
        .where((a) =>
            InternetAddress.tryParse(a)?.type == InternetAddressType.IPv4)
        .firstOrNull;
    if (ipv4 == null || service.port <= 0) return;
    _dialling.add(service.name);
    unawaited(_dial(node, service.name, ipv4, service.port));
  }

  Future<void> _dial(
      ConnectNode node, String instance, String host, int port) async {
    try {
      final socket =
          await Socket.connect(host, port, timeout: const Duration(seconds: 4));
      if (_node != node) {
        socket.destroy();
        return;
      }
      final connection = node.attachInitiator(
        SocketConnectChannel(socket),
        onAuthenticated: (deviceId) {
          _instancePeer[instance] = deviceId;
          _backoff.remove(instance);
        },
      );
      unawaited(connection.done.then((_) {
        // Failed auth (a stranger's Btmus, or a different ID) and dead
        // sockets both back off per instance: 1 s → 30 s with jitter.
        final failures = (_backoff[instance]?.failures ?? 0) + 1;
        final seconds = min(30, 1 << min(failures - 1, 5));
        _backoff[instance] = (
          next: DateTime.now().add(
              Duration(seconds: seconds, milliseconds: _random.nextInt(500))),
          failures: failures,
        );
      }));
    } catch (_) {
      final failures = (_backoff[instance]?.failures ?? 0) + 1;
      _backoff[instance] = (
        next: DateTime.now()
            .add(Duration(seconds: min(30, 1 << min(failures - 1, 5)))),
        failures: failures,
      );
    } finally {
      _dialling.remove(instance);
    }
  }

  // ── Local playback: state out, commands in. Zero handler changes. ──

  ConnectPlaybackState _localState() {
    final playback = _handler.playbackState.value;
    final track = _handler.currentTrack;
    final durationMs = _handler.mediaItem.value?.duration?.inMilliseconds ??
        (track == null ? 0 : track.durationSeconds * 1000);
    return ConnectPlaybackState(
      playing: playback.playing,
      title: track?.title,
      artist: track?.artist,
      durationMs: durationMs,
      positionMs: playback.position.inMilliseconds,
      positionAtMs: DateTime.now().millisecondsSinceEpoch,
      shuffle: _handler.isShuffleEnabled,
      repeat: switch (_handler.repeatMode) {
        AudioServiceRepeatMode.one => 'one',
        AudioServiceRepeatMode.all || AudioServiceRepeatMode.group => 'all',
        AudioServiceRepeatMode.none => 'none',
      },
      boost: _handler.audioSettings.volumeMultiplier.clamp(1.0, 3.0),
      volume: _handler.audioSettings.playbackVolume.clamp(0.0, 1.0),
      index: playback.queueIndex ?? -1,
      queueLength: _handler.currentTracks.length,
    );
  }

  void _stateMaybeChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      final s = _localState();
      // Position alone is not a change; the 2 s tick covers it.
      final signature = '${s.playing}|${s.title}|${s.artist}|'
          '${s.durationMs}|${s.shuffle}|${s.repeat}|${s.boost}|${s.volume}|'
          '${s.index}|${s.queueLength}';
      if (signature != _lastSignature) {
        _lastSignature = signature;
        _node?.broadcastState();
      }
    });
  }

  Future<bool> _execute(ConnectCommand command) async {
    switch (command.name) {
      case 'play':
        await _handler.play();
      case 'pause':
        await _handler.pause();
      case 'next':
        await _handler.skipToNext();
      case 'previous':
        await _handler.skipToPrevious();
      case 'seek':
        final seekMs = command.seekMs;
        if (seekMs == null) return false;
        final durationMs = _localState().durationMs;
        final maxMs = durationMs > 500 ? durationMs - 500 : durationMs;
        await _handler
            .seek(Duration(milliseconds: seekMs.clamp(0, max(0, maxMs))));
      case 'shuffle':
        final on = command.shuffle;
        if (on == null) return false;
        await _handler.setShuffleMode(
            on ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none);
      case 'repeat':
        final repeat = command.repeat;
        if (repeat == null) return false;
        await _handler.setRepeatMode(switch (repeat) {
          'one' => AudioServiceRepeatMode.one,
          'all' => AudioServiceRepeatMode.all,
          _ => AudioServiceRepeatMode.none,
        });
      case 'boost':
        final boost = command.boost;
        if (boost == null) return false;
        // Btmus software Boost presets only, 100–300%. Never a fake
        // system volume, never below the phone's own volume.
        final preset = AudioSettings.boostPresets
            .reduce((a, b) => (a - boost).abs() <= (b - boost).abs() ? a : b);
        await _handler.applyAudioSettings(
            _handler.audioSettings.copyWith(volumeMultiplier: preset));
      case 'volume':
        // 4.2 (item 2): remote volume. 0.0..1.0 of the peer's plain
        // playback volume (software attenuation on top of Boost). The
        // peer's Boost preset is left untouched.
        final volume = command.volume;
        if (volume == null) return false;
        await _handler.applyAudioSettings(_handler.audioSettings
            .copyWith(playbackVolume: volume.clamp(0.0, 1.0)));
      case 'jamSync':
        // 4.2 Jam (item 3): leader asks — just broadcast our state so the
        // leader's checker sees our real position.
        _node?.broadcastState();
      case 'jamFix':
        // 4.2 Jam (item 3): [seekMs] is the target the leader computed
        // (leader position + hop lead). Seek there like any normal seek.
        final targetMs = command.seekMs;
        if (targetMs == null) return false;
        final localMax = _localState().durationMs;
        final maxMs = localMax > 500 ? localMax - 500 : localMax;
        await _handler
            .seek(Duration(milliseconds: targetMs.clamp(0, max(0, maxMs))));
      case 'jamStart':
        // 4.2 Jam (item 3): play the SAME song here too, so two or more
        // phones start it together. Match the leader's track in OUR own
        // library by track id first, then by title (the two phones' ids
        // differ — the same file was imported separately).
        final tracks = await _library.getAllTracks();
        if (tracks.isEmpty) return false;
        final local = _matchJamTrack(tracks, command);
        if (local < 0) return false;
        await _handler.setTrackQueueAndPlay(tracks, initialIndex: local);
        if (command.seekMs != null && command.seekMs! > 0) {
          await _handler.seek(Duration(milliseconds: command.seekMs!));
        }
        jamActive = true;
        notifyListeners();
      default:
        return false;
    }
    return true;
  }

  /// Match a jamStart command against this phone's library: exact track
  /// id first, then a normalised title (+ artist if both present).
  /// Returns the index or -1.
  int _matchJamTrack(List<Track> tracks, ConnectCommand command) {
    final id = command.trackId;
    if (id != null && id.isNotEmpty) {
      final byId = tracks.indexWhere((t) => t.id == id);
      if (byId >= 0) return byId;
    }
    final wanted = (command.title ?? '').trim().toLowerCase();
    if (wanted.isEmpty) return -1;
    final exact = tracks.indexWhere((t) => t.title.trim().toLowerCase() == wanted);
    if (exact >= 0) return exact;
    // Loose: one title contains the other (e.g. "Song (Remaster)").
    return tracks.indexWhere((t) {
      final title = t.title.trim().toLowerCase();
      return title.isNotEmpty && (title.contains(wanted) || wanted.contains(title));
    });
  }

  // ── Jam (4.2, item 3): sync checker + drift fixer ─────────────────────

  /// The last checker pass, or null before the first one.
  JamCheckResult? lastJamCheck;
  DateTime? _lastJamCheckAt;

  /// True once this phone is in a Jam session (leader or joined peer).
  bool jamActive = false;

  /// Start a Jam session: this phone becomes the leader. It broadcasts
  /// the current track + position (jamStart) so connected phones play
  /// the SAME song together, then every 2 s the leader checks drift and
  /// fixes it automatically until [stopJam].
  Future<void> startJam() async {
    if (_node == null) return;
    jamActive = true;
    final track = _handler.currentTrack;
    if (track != null) {
      final pos = _localState().positionMs;
      for (final peer in _node!.peers) {
        _node!.sendCommand(
          peer.deviceId,
          ConnectCommand(
            'jamStart',
            cmdId: 'jamstart-${DateTime.now().microsecondsSinceEpoch}',
            trackId: track.id,
            title: track.title,
            seekMs: pos,
          ),
        );
      }
    }
    _jamTimer?.cancel();
    _jamTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (jamActive) unawaited(jamCheckAndFix());
    });
    await jamCheckAndFix();
    notifyListeners();
  }

  /// Leave the Jam session; the auto-fix timer stops.
  void stopJam() {
    jamActive = false;
    _jamTimer?.cancel();
    _jamTimer = null;
    notifyListeners();
  }

  Timer? _jamTimer;

  /// One checker pass over every connected peer:
  ///  1. ask each peer to report its state (jamSync command);
  ///  2. let the state updates arrive (a short wait proportional to a
  ///     normal LAN round-trip);
  ///  3. compare the peer's extrapolated position with ours (minus half
  ///     the measured round-trip) and record a [JamDriftSample].
  Future<JamCheckResult> jamCheck() async {
    final node = _node;
    final leader = _localState();
    if (node == null) {
      return JamCheckResult(
          leaderPositionMs: leader.positionMs, samples: const []);
    }
    final started = DateTime.now();
    for (final peer in node.peers) {
      node.sendCommand(
        peer.deviceId,
        ConnectCommand('jamSync', cmdId: 'jam-${DateTime.now().microsecondsSinceEpoch}'),
      );
    }
    // Wait ~250 ms for the peers' `state` messages to land. On a LAN this
    // is several round-trips; the actual RTT is measured after.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    final selfNow = _localState().positionMs;
    final samples = <JamDriftSample>[];
    for (final peer in node.peers) {
      final s = peer.state;
      if (s == null) continue;
      // peer.positionNowMs extrapolates using the local receipt clock.
      final peerPos = peer.positionNowMs;
      samples.add(JamDriftSample(
        peerId: peer.deviceId,
        label: peer.name,
        peerPositionMs: peerPos,
        leaderPositionMs: selfNow,
        rttMs: elapsed,
      ));
    }
    final result = JamCheckResult(
      leaderPositionMs: selfNow,
      samples: samples,
      atMs: DateTime.now().millisecondsSinceEpoch,
    );
    lastJamCheck = result;
    _lastJamCheckAt = DateTime.now();
    notifyListeners();
    return result;
  }

  /// Runs the checker and, for peers drifting past [jamFixThresholdMs],
  /// sends a [jamFix] seek to the leader's position + hop lead.
  Future<JamCheckResult> jamCheckAndFix() async {
    final check = await jamCheck();
    final plan = planJamFix(check);
    if (!plan.isEmpty) {
      final node = _node;
      if (node != null) {
        for (final entry in plan.targets.entries) {
          node.sendCommand(
            entry.key,
            ConnectCommand(
              'jamFix',
              cmdId: 'fix-${DateTime.now().microsecondsSinceEpoch}',
              seekMs: entry.value,
            ),
          );
        }
      }
    }
    return check;
  }

  /// Exposed for the UI: ms since the last checker pass.
  int? get jamAgeMs => _lastJamCheckAt == null
      ? null
      : DateTime.now().difference(_lastJamCheckAt!).inMilliseconds;

  // ── Deliberate ID / name changes (Connect screen only) ──

  Future<void> setId(String id) async {
    await _identity.saveId(id);
    _connectId = id.trim();
    await _teardownNetwork();
    _backoff.clear();
    _instancePeer.clear();
    await startIfConfigured();
  }

  Future<void> removeId() async {
    await _identity.removeId();
    _connectId = null;
    _status = null;
    await _teardownNetwork();
    notifyListeners();
  }

  Future<void> setDeviceName(String name) async {
    await _identity.saveDeviceName(name);
    _deviceName =
        await _identity.deviceName() ?? (Platform.isIOS ? 'iPhone' : 'Android');
    _node?.deviceName = _deviceName;
    _node?.broadcastPresence();
    notifyListeners();
  }

  Future<void> _teardownNetwork() async {
    _stateTimer?.cancel();
    _rebrowseTimer?.cancel();
    _debounce?.cancel();
    _jamTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    for (final sub in _handlerSubs) {
      await sub.cancel();
    }
    _handlerSubs.clear();
    await _discoverySub?.cancel();
    _discoverySub = null;
    try {
      await _discovery?.stop();
    } catch (_) {}
    try {
      await _broadcast?.stop();
    } catch (_) {}
    _discovery = null;
    _broadcast = null;
    await _server?.close();
    _server = null;
    await _nodeSub?.cancel();
    _nodeSub = null;
    await _node?.close(); // closes the engine with it
    _node = null;
    await _engineSub?.cancel();
    _engineSub = null;
    _engine = null;
    _instanceName = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Rediscovery, not stored IPs. No user input, no re-pairing.
      if (_node == null) {
        unawaited(startIfConfigured());
      } else if (peers.isEmpty) {
        unawaited(_restartDiscovery());
      }
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    unawaited(_teardownNetwork());
    super.dispose();
  }
}
