// Remote control for one connected peer (mockup 05). Sharbon rides the
// progress line, position is extrapolated between the peer's updates,
// seek sends on release, Boost is labelled Boost — Btmus gain, never the
// other phone's hardware volume. Commands to a peer that vanished are
// dropped with a visible message, never queued.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/platform_copy.dart';
import '../../app/theme/btt_theme.dart';
import '../../data/models/audio_settings.dart';
import '../player/sharbon_cursor.dart';
import 'connect_library.dart';
import 'connect_library_screen.dart';
import 'connect_offer_dialog.dart';
import 'connect_protocol.dart';
import 'connect_service.dart';

class ConnectRemoteScreen extends StatefulWidget {
  const ConnectRemoteScreen(
      {super.key, required this.service, required this.deviceId});
  final ConnectService service;
  final String deviceId;

  @override
  State<ConnectRemoteScreen> createState() => _ConnectRemoteScreenState();
}

class _ConnectRemoteScreenState extends State<ConnectRemoteScreen> {
  Timer? _tick;
  double? _scrubMs;

  /// 4.2 (item 2): local drag value for the remote VOLUME slider while
  /// the finger is down; committed to the peer on release.
  double? _scrubVolume;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _send(ConnectCommand command) {
    if (!widget.service.sendCommand(widget.deviceId, command)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Not reachable — command dropped, not queued.')));
    }
  }

  String _time(int ms) {
    final s = (ms / 1000).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('REMOTE',
            style: TextStyle(
                color: BttColors.textMuted,
                fontSize: 11.5,
                letterSpacing: 2.4)),
        centerTitle: true,
      ),
      body: ConnectOfferListener(
        service: widget.service,
        child: ListenableBuilder(
          listenable: widget.service,
          builder: (context, _) {
            final peer = widget.service.peer(widget.deviceId);
            if (peer == null) {
              return Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Not reachable. Open Btmus or press play on that phone, '
                  'on the same Wi-Fi. '
                  '${PlatformCopy.current.connectRemoteUnreachableNote}',
                  style: TextStyle(
                      color: BttColors.textSecondary,
                      fontSize: 13.5,
                      height: 1.5),
                ),
              );
            }
            final state = peer.state ?? const ConnectPlaybackState();
            final durationMs = state.durationMs;
            final positionMs = (_scrubMs ?? peer.positionNowMs.toDouble())
                .clamp(0.0, durationMs > 0 ? durationMs.toDouble() : 1.0);
            return ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
              children: [
                Row(
                  children: [
                    Icon(Icons.smartphone,
                        color: BttColors.textSecondary, size: 24),
                    const SizedBox(width: BttSpacing.s16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('CONTROLLING',
                              style: TextStyle(
                                  color: BttColors.textMuted,
                                  fontSize: 11.5,
                                  letterSpacing: 2.4)),
                          const SizedBox(height: 4),
                          Text(peer.name, style: text.headlineMedium),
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
                const SizedBox(height: BttSpacing.s16),
                if (peer.caps.contains(connectCapLibrary))
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => ConnectLibraryScreen(
                                service: widget.service,
                                deviceId: widget.deviceId))),
                    icon: const Icon(Icons.library_music, size: 17),
                    label: Text('Browse ${peer.name}\'s library'),
                  )
                else
                  Text(
                    'Update Btmus on ${peer.name} (or turn library sharing '
                    'on there) to browse its library.',
                    style:
                        TextStyle(color: BttColors.textMuted, fontSize: 12.5),
                  ),
                const SizedBox(height: BttSpacing.s24),
                Center(
                  child: SharbonCursor(
                    size: 72,
                    outlineColor: BttColors.textPrimary.withValues(alpha: 0.35),
                    eyeColor: BttColors.textPrimary,
                  ),
                ),
                const SizedBox(height: BttSpacing.s24),
                Text(state.hasTrack ? state.title! : 'Nothing playing',
                    style: text.displayMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
                const SizedBox(height: BttSpacing.s8),
                Text(
                  state.artist ??
                      (state.queueLength > 0
                          ? 'Queue of ${state.queueLength}'
                          : 'Open a track on ${peer.name}'),
                  style:
                      TextStyle(color: BttColors.textSecondary, fontSize: 13.5),
                ),
                const SizedBox(height: BttSpacing.s24),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    thumbShape: const SharbonThumbShape(),
                    activeTrackColor: BttColors.accentMagenta,
                    inactiveTrackColor: BttColors.borderStrong,
                    overlayShape: SliderComponentShape.noOverlay,
                    trackHeight: 3,
                  ),
                  child: Slider(
                    value: positionMs,
                    max: durationMs > 0 ? durationMs.toDouble() : 1,
                    onChanged: durationMs > 0
                        ? (v) => setState(() => _scrubMs = v)
                        : null,
                    onChangeEnd: durationMs > 0
                        ? (v) {
                            setState(() => _scrubMs = null);
                            _send(ConnectCommand('seek', seekMs: v.round()));
                          }
                        : null,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_time(positionMs.round()),
                        style: TextStyle(
                            color: BttColors.textSecondary,
                            fontSize: 11.5,
                            fontFamily: 'monospace')),
                    Text(
                        durationMs > 0
                            ? '-${_time(durationMs - positionMs.round())}'
                            : '--:--',
                        style: TextStyle(
                            color: BttColors.textMuted,
                            fontSize: 11.5,
                            fontFamily: 'monospace')),
                  ],
                ),
                const SizedBox(height: BttSpacing.s16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      tooltip: 'Shuffle',
                      icon: Icon(Icons.shuffle,
                          color: state.shuffle
                              ? BttColors.accentPink
                              : BttColors.textMuted),
                      onPressed: () => _send(
                          ConnectCommand('shuffle', shuffle: !state.shuffle)),
                    ),
                    IconButton(
                      tooltip: 'Previous',
                      iconSize: 32,
                      icon: Icon(Icons.skip_previous,
                          color: BttColors.textPrimary),
                      onPressed: () => _send(const ConnectCommand('previous')),
                    ),
                    InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _send(
                          ConnectCommand(state.playing ? 'pause' : 'play')),
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                            color: BttColors.textPrimary,
                            shape: BoxShape.circle),
                        child: Icon(
                            state.playing ? Icons.pause : Icons.play_arrow,
                            size: 32,
                            color: BttColors.bgObsidian),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Next',
                      iconSize: 32,
                      icon: Icon(Icons.skip_next, color: BttColors.textPrimary),
                      onPressed: () => _send(const ConnectCommand('next')),
                    ),
                    IconButton(
                      tooltip: 'Repeat: ${state.repeat}',
                      icon: Icon(
                          state.repeat == 'one'
                              ? Icons.repeat_one
                              : Icons.repeat,
                          color: state.repeat == 'none'
                              ? BttColors.textMuted
                              : BttColors.accentPink),
                      onPressed: () => _send(ConnectCommand('repeat',
                          repeat: switch (state.repeat) {
                            'none' => 'all',
                            'all' => 'one',
                            _ => 'none',
                          })),
                    ),
                  ],
                ),
                const SizedBox(height: BttSpacing.s24),
                // 4.2 (item 2): remote VOLUME — attenuates the peer's
                // plain player volume (0–100%). Separate from Boost.
                Row(
                  children: [
                    Text('VOLUME',
                        style: TextStyle(
                            color: BttColors.textMuted,
                            fontSize: 11.5,
                            letterSpacing: 2.4)),
                    const Spacer(),
                    Text('${(state.volume * 100).round()}%',
                        style: TextStyle(
                            color: BttColors.textSecondary,
                            fontSize: 11.5,
                            fontFamily: 'monospace')),
                  ],
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: BttColors.accentMagenta,
                    inactiveTrackColor: BttColors.borderStrong,
                    overlayShape: SliderComponentShape.noOverlay,
                    trackHeight: 3,
                  ),
                  child: Slider(
                    value: (_scrubVolume ?? state.volume).clamp(0.0, 1.0),
                    onChanged: (v) => setState(() => _scrubVolume = v),
                    onChangeEnd: (v) {
                      setState(() => _scrubVolume = null);
                      _send(ConnectCommand('volume',
                          volume: v.clamp(0.0, 1.0)));
                    },
                  ),
                ),
                const SizedBox(height: BttSpacing.s16),
                Row(
                  children: [
                    Text('BOOST',
                        style: TextStyle(
                            color: BttColors.textMuted,
                            fontSize: 11.5,
                            letterSpacing: 2.4)),
                    const Spacer(),
                    Text('${(state.boost * 100).round()}%',
                        style: TextStyle(
                            color: BttColors.textSecondary,
                            fontSize: 11.5,
                            fontFamily: 'monospace')),
                  ],
                ),
                const SizedBox(height: BttSpacing.s8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final preset in AudioSettings.boostPresets)
                      ChoiceChip(
                        label: Text('${(preset * 100).round()}'),
                        selected: (state.boost - preset).abs() < 0.01,
                        onSelected: (_) =>
                            _send(ConnectCommand('boost', boost: preset)),
                      ),
                  ],
                ),
                const SizedBox(height: BttSpacing.s16),
                Text(
                  'Boost is Btmus gain, 100–300% — not ${peer.name}\'s '
                  'hardware volume, and it cannot go below it.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: BttColors.textMuted, fontSize: 12.5),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
