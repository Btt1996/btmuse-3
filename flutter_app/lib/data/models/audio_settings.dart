class AudioSettings {
  final double volumeMultiplier; // 1.0 = 100%, up to 3.0 = 300%
  final bool limiterEnabled;
  final bool normalizeVolume;
  final double playbackSpeed;
  final String eqPreset;

  /// 4.2 (item 2): software playback volume 0.0..1.0, applied on top of
  /// the boost multiplier. Used by Connect remote volume. 1.0 = full
  /// (normal). Never a hardware volume.
  final double playbackVolume;

  /// Standalone crossfade (Phase 3, S-3): applies whenever it is on,
  /// regardless of Smart Remix. Previously these fields lived on
  /// [SmartRemixConfig], which forced users to enable a sequencing feature
  /// just to get overlap between ordinary tracks. The native equal-power
  /// crossfade itself is unchanged; only the gate moved.
  /// Ahmed 2026-12-25: crossing 100% on the player volume line
  /// (boost to 300%) requires enabling this in Settings first.
  final bool boostOver100Enabled;
  final bool crossfadeEnabled;
  final double crossfadeSeconds; // overlap duration, seconds (was int 6)

  const AudioSettings({
    this.volumeMultiplier = 1.0,
    this.limiterEnabled = true,
    this.normalizeVolume = true,
    this.playbackSpeed = 1.0,
    this.eqPreset = 'Balanced',
    this.playbackVolume = 1.0,
    this.boostOver100Enabled = false,
    this.crossfadeEnabled = false,
    this.crossfadeSeconds = 6.0,
  });

  static const List<double> boostPresets = [1.0, 1.25, 1.5, 2.0, 2.5, 3.0];
  static const List<String> eqPresets = [
    'Balanced',
    'Warm Bass',
    'Vocal Clarity',
    'Late Night',
    'Studio Bright',
  ];

  int get boostPercent => (volumeMultiplier * 100).round();

  bool get isExtremeBoost => volumeMultiplier > 1.5;

  AudioSettings copyWith({
    double? volumeMultiplier,
    bool? limiterEnabled,
    bool? normalizeVolume,
    double? playbackSpeed,
    String? eqPreset,
    double? playbackVolume,
    bool? boostOver100Enabled,
    bool? crossfadeEnabled,
    double? crossfadeSeconds,
  }) {
    return AudioSettings(
      volumeMultiplier: volumeMultiplier ?? this.volumeMultiplier,
      limiterEnabled: limiterEnabled ?? this.limiterEnabled,
      normalizeVolume: normalizeVolume ?? this.normalizeVolume,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      eqPreset: eqPreset ?? this.eqPreset,
      playbackVolume: (playbackVolume ?? this.playbackVolume).clamp(0.0, 1.0),
      boostOver100Enabled: boostOver100Enabled ?? this.boostOver100Enabled,
      crossfadeEnabled: crossfadeEnabled ?? this.crossfadeEnabled,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
    );
  }
}
