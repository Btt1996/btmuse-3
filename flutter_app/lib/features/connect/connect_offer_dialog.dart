// Push consent: the receiving phone always decides, explicitly.
//
// [ConnectOfferListener] watches the service's pending offer and shows
// the dialog while foregrounded. It is mounted on the Connect screens;
// the app shell should also mount it once around the home scaffold so a
// push can be accepted from anywhere (see 3.2-laneB-notes.md — app.dart
// is another lane's file). If nobody answers within the offer timeout
// the engine declines; there is no silent accept and no notification
// machinery in 3.2.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/btt_theme.dart';
import 'connect_service.dart';

String connectFormatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

String connectFormatDuration(int seconds) {
  if (seconds <= 0) return '';
  final m = seconds ~/ 60;
  final s = (seconds % 60).toString().padLeft(2, '0');
  return m >= 60
      ? '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}:$s'
      : '$m:$s';
}

/// The honest limits, worded once and reused on every Connect surface.
const String connectTrustedWifiLine =
    'Same trusted Wi-Fi only: Connect is authenticated, but not encrypted, '
    'so someone able to sniff this network could read listings and files. '
    'Nothing passes through a server.';

const String connectForegroundLine =
    'Keep Btmus open (or playing) on both phones during transfer. A '
    'paused-for-long or closed phone cannot answer.';

class ConnectOfferListener extends StatefulWidget {
  const ConnectOfferListener(
      {super.key, required this.service, required this.child});
  final ConnectService service;
  final Widget child;

  @override
  State<ConnectOfferListener> createState() => _ConnectOfferListenerState();
}

class _ConnectOfferListenerState extends State<ConnectOfferListener> {
  // Static: Connect, Remote, Library (and later the app shell) may all
  // be mounted at once — one consent dialog, never a stack of them.
  static String? _showingXferId;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_maybeShow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
  }

  @override
  void dispose() {
    widget.service.removeListener(_maybeShow);
    super.dispose();
  }

  void _maybeShow() {
    final pending = widget.service.pendingOffer;
    if (!mounted || pending == null || _showingXferId == pending.xferId) {
      return;
    }
    _showingXferId = pending.xferId;
    final messenger = ScaffoldMessenger.of(context);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ListenableBuilder(
        listenable: widget.service,
        builder: (context, _) {
          final current = widget.service.pendingOffer;
          if (current?.xferId != pending.xferId) {
            // Timed out, cancelled or answered elsewhere: close quietly.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (dialogContext.mounted) Navigator.of(dialogContext).pop();
            });
            return const SizedBox.shrink();
          }
          return AlertDialog(
            title: Text('${pending.peerName} wants to send a song'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pending.track.title,
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  [
                    if (pending.track.artist.isNotEmpty) pending.track.artist,
                    connectFormatBytes(pending.sizeBytes),
                    if (pending.track.format.isNotEmpty) pending.track.format,
                  ].join(' · '),
                  style:
                      TextStyle(color: BttColors.textSecondary, fontSize: 13.5),
                ),
                const SizedBox(height: BttSpacing.s12),
                Text(connectForegroundLine,
                    style:
                        TextStyle(color: BttColors.textMuted, fontSize: 12.5)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => widget.service.declinePendingOffer(),
                child: const Text('Decline'),
              ),
              FilledButton(
                onPressed: () {
                  unawaited(widget.service.acceptPendingOffer().then((o) {
                    messenger.showSnackBar(SnackBar(
                        content: Text(o.title.isEmpty
                            ? o.message
                            : '${o.title} — ${o.message}')));
                  }));
                },
                child: const Text('Accept'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() => _showingXferId = null));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
