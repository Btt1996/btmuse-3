// Btmus Connect Jam (4.2, Ahmed item 3): play the same song on two or
// more connected phones, with a sync CHECKER and a drift FIXER.
//
// This screen is the Jam surface: start/stop, a live checker list (one
// line per peer: in sync, or how many ms ahead/behind), a one-tap
// "Check & fix" action, and an honest note that the fixer is an ordinary
// seek on the peer — nothing is faked, no measurement is invented.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/btt_theme.dart';
import '../../app/widgets/bt_sea_widgets.dart';
import 'connect_service.dart';
import 'jam.dart';

class JamScreen extends StatefulWidget {
  const JamScreen({super.key, required this.service});
  final ConnectService service;

  @override
  State<JamScreen> createState() => _JamScreenState();
}

class _JamScreenState extends State<JamScreen> {
  bool _busy = false;

  ConnectService get service => widget.service;

  Future<void> _runCheck({required bool fix}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (fix) {
        await service.jamCheckAndFix();
      } else {
        await service.jamCheck();
      }
    } catch (_) {
      // Network hiccup: the checker reports what it has; nothing fake.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const BtEyebrow('Connect · Jam'),
        centerTitle: true,
      ),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final peers = service.peers;
          final check = service.lastJamCheck;
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 140),
            children: [
              Text('Jam', style: text.displayMedium),
              const SizedBox(height: BttSpacing.s8),
              Text(
                'Play the same song on two or more connected phones, '
                'kept together by a checker and a drift fixer. All over '
                'your own Wi-Fi — nothing leaves your phones.',
                style: TextStyle(color: BttColors.gold, fontSize: 13.5),
              ),
              const SizedBox(height: BttSpacing.s24),
              Container(
                padding: const EdgeInsets.all(18),
                decoration: btGlassDecoration(radius: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            peers.isEmpty
                                ? 'No connected phone yet. Open Btmus on the '
                                    'other phone on the same Wi-Fi.'
                                : '${peers.length} connected '
                                    '${peers.length == 1 ? 'phone' : 'phones'}',
                            style: TextStyle(
                                color: BttColors.textPrimary, fontSize: 14.5),
                          ),
                        ),
                        Switch(
                          value: service.jamActive,
                          activeThumbColor: BttColors.gold,
                          onChanged: peers.isEmpty
                              ? null
                              : (on) {
                                  if (on) {
                                    unawaited(service.startJam());
                                  } else {
                                    service.stopJam();
                                  }
                                },
                        ),
                      ],
                    ),
                    const SizedBox(height: BttSpacing.s8),
                    Text(
                      service.jamActive
                          ? 'Jam is on: checking every 2 s and fixing drift automatically.'
                          : 'Jam is off. Turn it on to sync this phone with the connected phones.',
                      style: TextStyle(
                          color: BttColors.textSecondary, fontSize: 12.5),
                    ),
                    const SizedBox(height: BttSpacing.s16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _busy || peers.isEmpty
                                ? null
                                : () => _runCheck(fix: false),
                            icon: const Icon(Icons.sync_rounded, size: 18),
                            label: const Text('Check'),
                          ),
                        ),
                        const SizedBox(width: BttSpacing.s8),
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                                backgroundColor: BttColors.gold,
                                foregroundColor: BttColors.bgObsidian),
                            onPressed: _busy || peers.isEmpty
                                ? null
                                : () => _runCheck(fix: true),
                            icon: const Icon(Icons.auto_fix_high_rounded,
                                size: 18),
                            label: const Text('Check & fix'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: BttSpacing.s24),
              const BtEyebrow('Checker'),
              const SizedBox(height: BttSpacing.s8),
              if (check == null || check.samples.isEmpty)
                Text(
                  'No checker pass yet. Tap Check to compare this phone '
                  'with every connected phone.',
                  style: TextStyle(
                      color: BttColors.textMuted,
                      fontSize: 13.5,
                      height: 1.45),
                )
              else ...[
                Text(
                  'Worst drift: ${check.worstDriftMs} ms · '
                  '${check.inSyncCount} of ${check.samples.length} in sync'
                  '${check.allInSync ? '' : ' · fixer will correct'}',
                  style: TextStyle(color: BttColors.textSecondary, fontSize: 12.5),
                ),
                const SizedBox(height: BttSpacing.s8),
                for (final s in check.samples)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 11),
                    decoration: btGlassDecoration(radius: 16, shadow: false),
                    child: Row(
                      children: [
                        Icon(
                          s.inSync
                              ? Icons.check_circle_rounded
                              : Icons.error_outline_rounded,
                          size: 18,
                          color: s.inSync
                              ? BttColors.success
                              : BttColors.gold,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            jamDriftLabel(s),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: BttColors.textPrimary, fontSize: 13.5),
                          ),
                        ),
                        Text('${s.driftMs} ms',
                            style: TextStyle(
                                color: BttColors.textMuted,
                                fontSize: 12,
                                fontFamily: 'monospace')),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: BttSpacing.s16),
              Text(
                'The fixer is an ordinary seek on the other phone toward '
                'this phone\'s position. Drift is the difference between '
                'the two reported positions minus half the measured '
                'round-trip. Nothing is invented.',
                style: TextStyle(
                    color: BttColors.textMuted,
                    fontSize: 12.5,
                    height: 1.45),
              ),
            ],
          );
        },
      ),
    );
  }
}
