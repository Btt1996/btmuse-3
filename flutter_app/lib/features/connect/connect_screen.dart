// Btmus Connect (Noir Salon mockup 05, honest wording): the two phones
// as objects joined by a gold thread, permanent ID masked, library
// sharing toggle, devices on this Wi-Fi with Remote / Library actions.
// Same-Wi-Fi and plaintext limits stated plainly. Internet control is
// spike-gated and is not faked here.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/platform_copy.dart';
import '../../app/theme/btt_theme.dart';
import '../../app/widgets/noir_salon.dart';
import 'connect_identity.dart';
import 'connect_library.dart';
import 'connect_library_screen.dart';
import 'connect_offer_dialog.dart';
import 'connect_node.dart';
import 'connect_providers.dart';
import 'connect_remote_screen.dart';
import 'connect_service.dart';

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
      backgroundColor: BttColors.bgObsidian,
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: ConnectOfferListener(
        service: service,
        child: NoirBackground(
          child: ListenableBuilder(
            listenable: service,
            builder: (context, _) => ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              children: [
                Container(
                  width: 44,
                  height: 3,
                  decoration: BoxDecoration(
                      gradient: BttColors.accentGradient,
                      borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(height: BttSpacing.s16),
                Text('Btmus Connect', style: text.displayLarge),
                const SizedBox(height: BttSpacing.s12),
                Text(
                  'Control playback, browse the other library and transfer '
                  'songs at original quality — directly phone to phone on '
                  'the same Wi-Fi. No server, no account.',
                  style:
                      TextStyle(color: BttColors.textSecondary, fontSize: 13.5),
                ),
                const SizedBox(height: BttSpacing.s24),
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
        _note('Generate an ID on one phone, then enter the same ID on the '
            'other. That is the whole pairing — after that they reconnect '
            'on their own whenever both are reachable.'),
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
      padding: const EdgeInsets.all(20),
      decoration: noirGlassDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _eyebrow('Your Connect ID')),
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

  /// Mockup 05: the two phones as objects, one gold thread between them.
  Widget _phonesHero(TextTheme text) {
    final peer = service.peers.isEmpty ? null : service.peers.first;
    Widget phone(String name, bool live) => Column(
          children: [
            Container(
              width: 74,
              height: 132,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [BttColors.plum, BttColors.bgObsidian],
                ),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                    color: live ? BttColors.gold : BttColors.borderStrong),
                boxShadow: BttColors.cardShadow,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: live ? noirGoldGradient() : null,
                        border: Border.all(color: BttColors.gold)),
                    child: Icon(Icons.music_note,
                        size: 17,
                        color: live ? BttColors.bgObsidian : BttColors.gold),
                  ),
                  const SizedBox(height: 12),
                  Container(
                      width: 36, height: 2, color: BttColors.borderStrong),
                  const SizedBox(height: 6),
                  Container(
                      width: 26, height: 2, color: BttColors.borderSubtle),
                ],
              ),
            ),
            const SizedBox(height: BttSpacing.s8),
            Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    TextStyle(color: BttColors.textSecondary, fontSize: 12.5)),
          ],
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      decoration: noirGlassDecoration(radius: 24),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: phone(service.deviceName, true)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 64),
                  child: Row(children: [
                    Expanded(
                        child: Container(
                            height: 1,
                            color: peer == null
                                ? BttColors.borderStrong
                                : BttColors.gold)),
                    Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: peer == null
                              ? BttColors.textMuted
                              : BttColors.success),
                    ),
                    Expanded(
                        child: Container(
                            height: 1,
                            color: peer == null
                                ? BttColors.borderStrong
                                : BttColors.gold)),
                  ]),
                ),
              ),
              Expanded(child: phone(peer?.name ?? 'Other phone', peer != null)),
            ],
          ),
          const SizedBox(height: BttSpacing.s12),
          Text(
            peer == null
                ? 'Waiting for your other phone on this Wi-Fi'
                : 'Connected · original quality, nothing leaves your two phones',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: peer == null ? BttColors.textMuted : BttColors.gold,
                fontSize: 12.5),
          ),
        ],
      ),
    );
  }

  Widget _shareCard(TextTheme text) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: noirGlassDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Share my library with paired phones',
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
      decoration: noirGlassDecoration(radius: 20, shadow: false),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.smartphone, color: BttColors.gold, size: 22),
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
