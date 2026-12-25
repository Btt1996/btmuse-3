// Btmus Connect Jam (4.2, Ahmed item 3): play the same song on two or more
// connected phones with a sync CHECKER (how far apart are they?) and a
// FIXER (nudge the drifting phone back onto the leader's clock).
//
// Pure Dart, no Flutter/plugins/dart:io — unit-testable.
//
// How it works on the wire (all over the existing authenticated Connect
// v1 channel, no new port, no new handshake):
//   leader → peers: ConnectCommand('jamSync', seekMs: leaderPositionMs)
//   peer   → leader: ConnectPlaybackState (its own positionMs sampled at
//                    positionAtMs) — the leader compares the peer's
//                    reported position against its own, correcting for
//                    the RTT the message spent on the wire.
//   leader → peer: ConnectCommand('jamFix', seekMs: targetMs) when the
//                  drift is above [jamFixThresholdMs].
//
// The "fix" is an ordinary seek on the peer (already implemented and
// honest): it never invents a measurement. Drift reported by the checker
// is the real difference between the two reported positions, minus the
// half-RTT estimate; nothing is faked.

/// Drift below this is inaudible in practice and left alone (no seek
/// thrash). ~80 ms is roughly one syllable — the checker reports it as
/// "in sync" under this threshold.
const int jamFixThresholdMs = 80;

/// A single checker sample: how far apart the two phones are.
class JamDriftSample {
  const JamDriftSample({
    required this.peerId,
    required this.peerPositionMs,
    required this.leaderPositionMs,
    required this.rttMs,
    this.label = '',
  });

  final String peerId;

  /// Peer's reported position extrapolated to now (on the leader's clock).
  final int peerPositionMs;

  /// Leader's own position at the same instant.
  final int leaderPositionMs;

  /// Round-trip time of the ping/state exchange, ms.
  final int rttMs;

  /// Display name of the peer (optional).
  final String label;

  /// Signed drift: positive = peer is AHEAD of the leader.
  /// Half the RTT is removed because the peer's position was sampled
  /// mid-flight.
  int get driftMs =>
      (peerPositionMs - leaderPositionMs) - (rttMs ~/ 2);

  bool get inSync => driftMs.abs() <= jamFixThresholdMs;
  bool get needsFix => !inSync;
}

/// Result of one checker pass.
class JamCheckResult {
  const JamCheckResult({
    required this.leaderPositionMs,
    required this.samples,
    this.atMs = 0,
  });

  final int leaderPositionMs;
  final List<JamDriftSample> samples;
  final int atMs;

  int get inSyncCount => samples.where((s) => s.inSync).length;
  int get driftedCount => samples.where((s) => s.needsFix).length;
  bool get allInSync => samples.isNotEmpty && driftedCount == 0;

  /// Worst absolute drift across the peers, ms (0 when no samples).
  int get worstDriftMs => samples.isEmpty
      ? 0
      : samples
          .map((s) => s.driftMs.abs())
          .reduce((a, b) => a > b ? a : b);
}

/// The pure decision used by the fixer: where each peer should seek to
/// land on the leader's clock. A tiny lead ([leadMs]) compensates for the
/// network hop the seek command itself needs.
class JamFixPlan {
  const JamFixPlan({required this.targets, this.leadMs = 40});
  final Map<String, int> targets; // peerId -> seek target ms
  final int leadMs;
  bool get isEmpty => targets.isEmpty;
}

/// Builds the fixer's per-peer targets from a checker pass. Peers already
/// in sync (under the threshold) are NOT touched — no needless seeks.
JamFixPlan planJamFix(JamCheckResult check, {int leadMs = 40}) {
  final targets = <String, int>{};
  for (final s in check.samples) {
    if (!s.needsFix) continue;
    // Aim at the leader's current position plus the small lead so the
    // peer lands on the beat rather than behind it by one hop.
    targets[s.peerId] = (check.leaderPositionMs + leadMs).clamp(0, 1 << 40);
  }
  return JamFixPlan(targets: targets, leadMs: leadMs);
}

/// Formats a checker line for the UI ("iPhone · +120 ms ahead").
String jamDriftLabel(JamDriftSample s) {
  final d = s.driftMs;
  if (s.inSync) {
    return '${s.label.isEmpty ? 'Phone' : s.label} · in sync (${d.abs()} ms)';
  }
  final dir = d > 0 ? 'ahead' : 'behind';
  return '${s.label.isEmpty ? 'Phone' : s.label} · ${d.abs()} ms $dir';
}
