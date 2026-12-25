// Btmus Connect (design v2, 08-connect, honest wording): eyebrow
// CONNECT, "Two phones, one sea", two tilted glass phone cards joined
// by a dotted link, permanent ID masked, library sharing toggle,
// devices on this Wi-Fi with Remote / Library actions. Same-Wi-Fi
// and plaintext limits stated plainly. Internet control is
// spike-gated and is not faked here. Pills are facts: PLAYING only
// while actually playing, CONNECTED only with a live peer.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/platform_copy.dart';
import '../../app/providers/app_providers.dart';
import '../../app/theme/btt_theme.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import 'connect_identity.dart';
import 'connect_library.dart';
import 'connect_library_screen.dart';
import 'connect_offer_dialog.dart';
import 'connect_node.dart';
import 'connect_providers.dart';
import 'connect_remote_screen.dart';
import 'connect_service.dart';
import 'jam_screen.dart';

class ConnectScreen extends ConsumerWidget {
  const ConnectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      _ConnectBody(ref.watch(connectServiceProvider));
}

class _ConnectBody extends StatefulWidget {
  const _ConnectBody(this.service);
  final ConnectService service;

  @override
  State<_ConnectBody> createState() => _ConnectBodyState();
}

class _ConnectBodyState extends State<_ConnectBody> {
  bool _showId = false;

  ConnectService get service => widget.service;

  @override
  void initState() {
    super.initState();
    // Foreground on purpose: the first discovery is what makes iOS show
    // its Local Network prompt (a background first try is silently denied).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(service.startIfConfigured());
    });
  }

  String get _masked {
    final id = service.connectId ?? '';
    if (id.startsWith('BT-')) return 'BT-••••-••••-••••-••••-••••';
    return '••••••••••••';
  }

  Future<void> _enterId({required bool changing}) async {
    final controller = TextEditingController();
    String? problem;
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(changing ? 'Change Connect ID' : 'Enter Connect ID'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Type the exact ID from your other phone, or a custom one. '
                'The ID is the password between your phones — a short or '
                'guessable custom ID can be guessed by someone on the same '
                'Wi-Fi. The generated ID is the safe choice.',
                style:
                    TextStyle(color: BttColors.textSecondary, fontSize: 13.5),
              ),
              const SizedBox(height: BttSpacing.s16),
              TextField(
                controller: controller,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: 'BT-XXXX-XXXX-…',
                  errorText: problem,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                final p = connectIdProblem(controller.text);
                if (p != null) {
                  setLocal(() => problem = p);
                } else {
                  Navigator.pop(context, controller.text.trim());
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (entered != null && mounted) await service.setId(entered);
  }

  Future<void> _confirm(
      String title, String body, Future<void> Function() run) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue')),
        ],
      ),
    );
    if (yes == true && mounted) await run();
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: service.deviceName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('This phone\'s name'),
        content: TextField(controller: controller, maxLength: 40),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (name != null && mounted) await service.setDeviceName(name);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: Navigator.of(context).canPop(),
      ),
      body: ConnectOfferListener(
        service: service,
        child: SeaBackground(
          child: ListenableBuilder(
            listenable: service,
            builder: (context, _) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 176),
              children: [
                const V2Head(
                  eyebrow: 'Connect',
                  headline: 'Two phones,\none sea',
                  sub: 'Your other phone joins with your permanent ID. '
                      'No account, no login.',
                ),
                const SizedBox(height: 8),
                Text(
                  'Control playback, browse the other library and transfer '
                  'songs at original quality — directly phone to phone on '
                  'the same Wi-Fi.',
                  style:
                      TextStyle(color: BttColors.textSecondary, fontSize: 13.5),
                ),
                const SizedBox(height: 28),
                _phonesHero(text),
                const SizedBox(height: BttSpacing.s24),
                if (!service.loaded)
                  const Center(child: CircularProgressIndicator())
                else if (!service.configured)
                  ..._setup(text)
                else ...[
                  _idCard(text),
                  const SizedBox(height: BttSpacing.s16),
                  _shareCard(text),
                  const SizedBox(height: BttSpacing.s24),
                  _eyebrow('Devices on this Wi-Fi'),
                  const SizedBox(height: BttSpacing.s8),
                  if (service.peers.isEmpty)
                    _note(
                        'No other phone reachable yet. Both phones need Btmus '
                        'open with the same ID, on the same Wi-Fi (not a guest '
                        'network). '
                        '${PlatformCopy.current.connectPeerUnreachableNote}')
                  else
                    for (final peer in service.peers) _peerRow(peer, text),
                  const SizedBox(height: BttSpacing.s12),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(service.searchAgain()),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Search again'),
                  ),
                ],
                if (service.status != null) ...[
                  const SizedBox(height: BttSpacing.s16),
                  Text(service.status!,
                      style:
                          TextStyle(color: BttColors.warning, fontSize: 13.5)),
                ],
                const SizedBox(height: BttSpacing.s32),
                _step(
                    '01',
                    'Same Wi-Fi, direct commands',
                    'The phones find each other on your network and talk '
                        'directly. Music and commands never pass through a server.'),
                _step(
                    '02',
                    'One permanent ID',
                    'Entered once and kept on this phone until you change or '
                        'remove it here. Uninstalling the app can erase it.'),
                _step(
                    '03',
                    'Internet control is not in this build',
                    'Different networks need a direct-connection test first. '
                        'Until that is proven on your phones, Connect is same '
                        'Wi-Fi only — no silent relay.'),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _eyebrow(String s) => Text(s.toUpperCase(),
      style: TextStyle(
          color: BttColors.textMuted,
          fontSize: 11.5,
          letterSpacing: 2.4,
          fontWeight: FontWeight.w500));

  Widget _note(String s) => Text(s,
      style: TextStyle(
          color: BttColors.textSecondary, fontSize: 13.5, height: 1.45));

  List<Widget> _setup(TextTheme text) => [
        _note('Device pairing works between any two devices — two '
            'iPhones, two Androids, or one of each. Generate an ID on one '
            'device, then enter the same ID on the other. That is the '
            'whole pairing — after that they reconnect on their own '
            'whenever both are reachable.'),
        const SizedBox(height: BttSpacing.s16),
        FilledButton(
          onPressed: () => unawaited(service.setId(generateConnectId())),
          child: const Text('Generate my Connect ID'),
        ),
        const SizedBox(height: BttSpacing.s8),
        OutlinedButton(
          onPressed: () => unawaited(_enterId(changing: false)),
          child: const Text('I already have an ID'),
        ),
      ];

  Widget _idCard(TextTheme text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: v2Glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Your Connect ID',
                      style: TextStyle(
                        color: Color(0xFFFAF9F5),
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Entered once, always yours',
                      style:
                          TextStyle(color: Color(0x9EFAF9F5), fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const V2Pill('BT-••••'),
              IconButton(
                tooltip: _showId ? 'Hide ID' : 'Show ID',
                icon: Icon(_showId ? Icons.visibility_off : Icons.visibility,
                    size: 19, color: BttColors.textSecondary),
                onPressed: () => setState(() => _showId = !_showId),
              ),
            ],
          ),
          const SizedBox(height: BttSpacing.s8),
          SelectableText(
            _showId ? (service.connectId ?? '') : _masked,
            style: TextStyle(
                color: BttColors.textPrimary,
                fontSize: 16,
                letterSpacing: 1.2,
                fontFamily: 'monospace'),
          ),
          const SizedBox(height: BttSpacing.s12),
          _note('This phone: ${service.deviceName}. The ID stays until you '
              'change it here — treat it like a password.'),
          const SizedBox(height: BttSpacing.s16),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: () async {
                    final id = service.connectId;
                    if (id == null) return;
                    await Clipboard.setData(ClipboardData(text: id));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Connect ID copied')));
                    }
                  },
                  child: const Text('Copy ID'),
                ),
              ),
              const SizedBox(width: BttSpacing.s8),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => unawaited(_enterId(changing: true)),
                  child: const Text('Change'),
                ),
              ),
            ],
          ),
          const SizedBox(height: BttSpacing.s8),
          Wrap(spacing: 4, children: [
            TextButton(
              onPressed: () => unawaited(_confirm(
                'Generate a new ID?',
                'The other phone will stop connecting until you enter the '
                    'new ID there too.',
                () => service.setId(generateConnectId()),
              )),
              child: const Text('New generated ID'),
            ),
            TextButton(
                onPressed: () => unawaited(_rename()),
                child: const Text('Rename phone')),
            TextButton(
              onPressed: () => unawaited(_confirm(
                'Remove Connect ID?',
                'Connect turns off on this phone. The ID is erased here; '
                    'your other phone keeps its copy.',
                service.removeId,
              )),
              child: Text('Remove', style: TextStyle(color: BttColors.danger)),
            ),
          ]),
        ],
      ),
    );
  }

  /// Design v2 (08-connect): two tilted glass phone cards joined by a
  /// dotted link. Pills are facts: PLAYING only while this phone is
  /// actually playing (real handler state), CONNECTED only with a
  /// live peer; otherwise READY / WAITING.
  Widget _phonesHero(TextTheme text) {
    final peer = service.peers.isEmpty ? null : service.peers.first;
    Widget phoneCard({
      required String label,
      required double angle,
      required bool dimLogo,
      required Widget pill,
    }) {
      return Transform.rotate(
        angle: angle,
        child: Container(
          width: 118,
          height: 208,
          decoration: v2Glass(radius: 30),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Opacity(
                opacity: dimLogo ? 0.55 : 1,
                child:
                    Image.asset('assets/images/bt_logo_white.png', height: 26),
              ),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: Color(0xB3FAF9F5), fontSize: 12),
                ),
              ),
              const SizedBox(height: 10),
              pill,
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Consumer(
                  builder: (context, ref, _) {
                    // Real playing state for the PLAYING pill; no
                    // handler override (tests) reads as not playing.
                    Stream<bool>? playingStream;
                    try {
                      playingStream = ref
                          .watch(audioHandlerProvider)
                          .playbackState
                          .map((s) => s.playing);
                    } catch (_) {
                      playingStream = null;
                    }
                    Widget card(bool playing) => phoneCard(
                          label: 'This phone',
                          angle: -0.087,
                          dimLogo: false,
                          pill: V2Pill(playing
                              ? 'PLAYING'
                              : (service.configured ? 'READY' : 'SET UP')),
                        );
                    if (playingStream == null) return card(false);
                    return StreamBuilder<bool>(
                      stream: playingStream,
                      builder: (context, snap) => card(snap.data ?? false),
                    );
                  },
                ),
                const SizedBox(width: 26),
                phoneCard(
                  label: peer?.name ?? 'Other phone',
                  angle: 0.087,
                  dimLogo: peer == null,
                  pill: V2Pill(peer != null ? 'CONNECTED' : 'WAITING',
                      terra: peer != null),
                ),
              ],
            ),
            // Dotted link between the phones (v2 dashed curve).
            Positioned(
              bottom: 52,
              child: IgnorePointer(
                child: CustomPaint(
                  size: const Size(170, 40),
                  painter: _DottedLinkPainter(live: peer != null),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          peer == null
              ? 'Waiting for your other phone on this Wi-Fi'
              : 'Connected · original quality, nothing leaves your two phones',
          textAlign: TextAlign.center,
          style: TextStyle(
              color:
                  peer == null ? BttColors.textMuted : const Color(0xFFBFE9F7),
              fontSize: 12.5),
        ),
      ],
    );
  }

  Widget _shareCard(TextTheme text) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: v2Glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Share my library with paired devices',
                        style: text.titleMedium),
                    const SizedBox(height: 4),
                    _note('Only a phone with your permanent ID can browse, '
                        'play or transfer from this library. Sending a song '
                        'still needs the other phone to accept it.'),
                  ],
                ),
              ),
              Switch(
                value: service.shareLibrary,
                activeThumbColor: BttColors.gold,
                onChanged: (v) => unawaited(service.setShareLibrary(v)),
              ),
            ],
          ),
          const SizedBox(height: BttSpacing.s12),
          Text('$connectTrustedWifiLine $connectForegroundLine',
              style: TextStyle(
                  color: BttColors.textMuted, fontSize: 12.5, height: 1.45)),
        ],
      ),
    );
  }

  Widget _peerRow(ConnectPeer peer, TextTheme text) {
    final state = peer.state;
    final subtitle = state == null
        ? 'Connected'
        : state.playing
            ? 'Connected · playing${state.hasTrack ? ' — ${state.title}' : ''}'
            : 'Connected · ${state.hasTrack ? 'paused — ${state.title}' : 'nothing playing'}';
    final canLibrary = peer.caps.contains(connectCapLibrary);
    final m = RegExp(r'Btmus (\d+)\.(\d+)').firstMatch(peer.app);
    final major = int.tryParse(m?.group(1) ?? '') ?? 0;
    final minor = int.tryParse(m?.group(2) ?? '') ?? 0;
    final is32 = major > 3 || (major == 3 && minor >= 2);
    final transfer = service.transferFor(peer.deviceId);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: v2Glass(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const V2IslandDisc(
                  kind: V2Island.night, icon: Icons.smartphone, size: 44),
              const SizedBox(width: BttSpacing.s16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(peer.name, style: text.titleMedium),
                    const SizedBox(height: 4),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: BttColors.textSecondary, fontSize: 12.5)),
                  ],
                ),
              ),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                    color: BttColors.success, shape: BoxShape.circle),
              ),
            ],
          ),
          if (transfer != null) ...[
            const SizedBox(height: BttSpacing.s12),
            LinearProgressIndicator(
                value: transfer.fraction,
                color: BttColors.gold,
                backgroundColor: BttColors.borderStrong),
            const SizedBox(height: 4),
            Text(
                '${transfer.direction == ConnectTransferDirection.receiving ? 'Receiving' : 'Sending'} '
                '${transfer.title} · ${connectFormatBytes(transfer.bytesDone)} of '
                '${connectFormatBytes(transfer.totalBytes)}',
                style: TextStyle(color: BttColors.textMuted, fontSize: 12.5)),
          ],
          const SizedBox(height: BttSpacing.s12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                          builder: (_) => ConnectRemoteScreen(
                              service: service, deviceId: peer.deviceId))),
                  icon: const Icon(Icons.settings_remote, size: 17),
                  label: const Text('Remote'),
                ),
              ),
              const SizedBox(width: BttSpacing.s8),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: BttColors.gold,
                      foregroundColor: BttColors.bgObsidian),
                  onPressed: canLibrary
                      ? () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                              builder: (_) => ConnectLibraryScreen(
                                  service: service, deviceId: peer.deviceId)))
                      : null,
                  icon: const Icon(Icons.library_music, size: 17),
                  label: const Text('Library'),
                ),
              ),
            ],
          ),
          const SizedBox(height: BttSpacing.s8),
          // 4.2 (item 3): Jam — sync checker + drift fixer across phones.
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => JamScreen(service: service))),
            icon: const Icon(Icons.waves_rounded, size: 17),
            label: const Text('Jam · sync phones'),
          ),
          if (!canLibrary) ...[
            const SizedBox(height: BttSpacing.s8),
            Text(
              is32
                  ? 'Library sharing is off on ${peer.name}. Turn it on in Connect there.'
                  : 'Update Btmus on ${peer.name} to browse its library. Remote control still works.',
              style: TextStyle(color: BttColors.textMuted, fontSize: 12.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _step(String n, String title, String body) => Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: BttColors.borderSubtle))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(n,
                style: TextStyle(
                    color: BttColors.textMuted,
                    fontSize: 11.5,
                    fontFamily: 'monospace')),
            const SizedBox(width: BttSpacing.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: BttColors.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  _note(body),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Dotted curve between the two phone cards (v2 dashed path).
class _DottedLinkPainter extends CustomPainter {
  final bool live;
  const _DottedLinkPainter({required this.live});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = live
          ? const Color(0xFFFF9BB0).withValues(alpha: 0.85)
          : const Color(0xFFFAF9F5).withValues(alpha: 0.45)
      ..style = PaintingStyle.fill;
    // Quadratic curve dipping between the cards, dots along it.
    const steps = 15;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = size.width * t;
      final y = size.height * (0.25 + 0.55 * 4 * t * (1 - t) * 0.5 + 0.2 * t);
      canvas.drawCircle(Offset(x, y.clamp(2, size.height - 2)), 1.8, paint);
    }
  }

  @override
  bool shouldRepaint(_DottedLinkPainter old) => old.live != live;
}

// ─── Design v2 shared pieces (lane-local copies; bt_sea_widgets is
// another lane's file). Values from screens.html: glass gradient
// white .11→.035, 1 px white .16 border, radius 28 cards, island
// cover discs 56 px with the liquid blob radius, pills 10.5 px
// letterspaced. ──────────────────────────────────────────────────────

/// v2 `.glass` card decoration.
BoxDecoration v2Glass({double radius = 28}) => BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x1CFAF9F5), Color(0x09FAF9F5)],
      ),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x29FAF9F5)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x73000000),
          blurRadius: 44,
          offset: Offset(0, 20),
        ),
      ],
    );

/// v2 eyebrow + headline + sub block (`.head`).
class V2Head extends StatelessWidget {
  final String eyebrow;
  final String headline;
  final String sub;
  const V2Head({
    super.key,
    required this.eyebrow,
    required this.headline,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          eyebrow.toUpperCase(),
          style: const TextStyle(
            color: Color(0x9EFAF9F5),
            fontSize: 10.5,
            letterSpacing: 2.7,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          headline,
          style: const TextStyle(
            color: Color(0xFFFAF9F5),
            fontSize: 40,
            height: 0.98,
            letterSpacing: -0.4,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          sub,
          style: const TextStyle(
            color: Color(0xA8FAF9F5),
            fontSize: 14,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

enum V2Island { blue, terra, ivory, night }

/// v2 liquid island disc (`.cover`): blob radius, white glyph, gloss.
///
/// Colour proportions (Ahmed, 2026-12-17): 52% dominant liquid /
/// 25% fixed ivory-neutral-grey-brown / 18% other palette colour /
/// 5% crimson (#8B192E) #8B192E as a liquid current in the pour. Dark base
/// stays dark — the ivory band is a muted neutral, never bright
/// paper. Radial stops carry the proportions across the disc.
class V2IslandDisc extends StatelessWidget {
  final V2Island kind;
  final IconData icon;
  final double size;
  const V2IslandDisc({
    super.key,
    required this.kind,
    required this.icon,
    this.size = 56,
  });

  @override
  Widget build(BuildContext context) {
    final (dominant, accent) = switch (kind) {
      V2Island.blue => (const Color(0xFF6D2797), const Color(0xFFC04D36)),
      V2Island.terra => (const Color(0xFFC04D36), const Color(0xFF6D2797)),
      V2Island.ivory => (const Color(0xFFB8AE9C), const Color(0xFF6D2797)),
      V2Island.night => (const Color(0xFF06384D), const Color(0xFFC04D36)),
    };
    // Fixed 25% neutral: ivory -> grey-brown, same on every disc.
    const neutralLight = Color(0xFFCFC8B8);
    const neutralDark = Color(0xFF8A8172);
    // Blob radius 34% 66% 58% 42% / 44% 38% 62% 56% of the disc.
    final r = BorderRadius.only(
      topLeft: Radius.elliptical(size * 0.34, size * 0.44),
      topRight: Radius.elliptical(size * 0.66, size * 0.38),
      bottomRight: Radius.elliptical(size * 0.58, size * 0.62),
      bottomLeft: Radius.elliptical(size * 0.42, size * 0.56),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 1.3,
          // 55 dominant / 25 neutral / 18 accent / 2 red rim.
          colors: [
            Color.lerp(dominant, Colors.white, 0.18)!,
            dominant,
            neutralLight,
            neutralDark,
            accent,
            const Color(0xFF8B192E),
          ],
          stops: const [0, 0.52, 0.68, 0.77, 0.95, 1.0],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 24,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Stack(
          children: [
            // Gloss.
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.45, -0.65),
                    radius: 0.9,
                    colors: [
                      Colors.white.withValues(alpha: 0.34),
                      Colors.white.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: Icon(
                icon,
                size: size * 0.42,
                color: kind == V2Island.ivory
                    ? const Color(0xFF06384D)
                    : Colors.white,
              ),
            ),
            // The 2%: one tiny crimson (#8B192E) dot, nothing more.
          ],
        ),
      ),
    );
  }
}

/// v2 `.pill` (blue) / `.pill.terra`.
class V2Pill extends StatelessWidget {
  final String label;
  final bool terra;
  const V2Pill(this.label, {super.key, this.terra = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: terra
            ? const Color(0xFFC04D36).withValues(alpha: 0.32)
            : const Color(0xFF9B2D86).withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: terra
              ? const Color(0xFFD51240).withValues(alpha: 0.5)
              : const Color(0xFFFF9BB0).withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        style: TextStyle(
          color: terra ? const Color(0xFFFFD9CC) : const Color(0xFFBFE9F7),
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
        ),
      ),
    );
  }
}

/// v2 list card: island disc, title, sub, then pill or chevron.
/// [indent] is the v2 stagger (alternate cards pushed 24 px right).
class V2Card extends StatelessWidget {
  final V2Island island;
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final bool chevron;
  final double indent;
  final VoidCallback? onTap;

  const V2Card({
    super.key,
    required this.island,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.chevron = false,
    this.indent = 0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(left: indent),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(28),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            decoration: v2Glass(),
            child: Row(
              children: [
                V2IslandDisc(kind: island, icon: icon),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Color(0xFFFAF9F5),
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          color: Color(0x9EFAF9F5),
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 10),
                  trailing!,
                ] else if (chevron) ...[
                  const SizedBox(width: 6),
                  const Icon(
                    Icons.chevron_right_rounded,
                    color: Color(0x8CFAF9F5),
                    size: 20,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
