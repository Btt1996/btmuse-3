import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../app/theme/btt_theme_variant.dart';
import '../../data/models/audio_settings.dart';
import '../../data/models/smart_remix_config.dart';

class SecureCredentialsStore {
  static const _telegramTokenKey = 'btmu_telegram_bot_token';
  // Bot-link import (v3.0.5, batch 2, item 4): the DOWNLOAD bot's token.
  // A separate key from the sync bot's token on purpose — this is a
  // different bot doing a different job.
  static const _botLinkTokenKey = 'btmu_telegram_botlink_token';
  // 3.2: the deleted identification/discovery features' keys and URL
  // fields (Shazam, VK, backend, bridge, Piped/Invidious, Jamendo) have
  // no accessors any more, so nothing in the app can read old values.
  static const _volumeMultKey = 'btmu_audio_volume_mult';
  static const _playbackVolumeKey = 'btmu_audio_playback_volume';
  static const _boostOver100Key = 'btmu_audio_boost_over_100_enabled';
  static const _limiterKey = 'btmu_audio_limiter';
  static const _normalizeKey = 'btmu_audio_normalize';
  static const _eqPresetKey = 'btmu_audio_eq_preset';
  static const _playbackSpeedKey = 'btmu_audio_playback_speed';
  static const _crossfadeEnabledKey = 'btmu_audio_crossfade_enabled';
  static const _crossfadeSecondsKey = 'btmu_audio_crossfade_seconds';
  // Legacy (Phase 3, S-3): read only by the crossfade migration in
  // loadAudioSettings; `SmartRemixConfig.enabled` was dropped as vestigial.
  static const _remixEnabledKey = 'btmu_remix_enabled';
  static const _remixModeKey = 'btmu_remix_mode';
  // Legacy (Phase 3, S-3): crossfade used to live on SmartRemixConfig.
  // The key is kept only so loadAudioSettings can migrate existing users
  // once (see below); nothing writes it anymore.
  static const _remixCrossfadeKey = 'btmu_remix_crossfade';
  static const _lastTrackIdKey = 'btmu_last_track_id';
  static const _lastPositionMsKey = 'btmu_last_position_ms';
  // Theme variant (v3.0.5, item 12) + custom font (item 9): plain
  // preferences, not secrets — a theme id and a file name, never a key.
  static const _themeVariantKey = 'btmu_theme_variant';
  static const _customFontFileKey = 'btmu_custom_font_file';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  Future<String?> getTelegramToken() =>
      _secureStorage.read(key: _telegramTokenKey);

  Future<void> setTelegramToken(String? token) async {
    if (token == null || token.trim().isEmpty) {
      await _secureStorage.delete(key: _telegramTokenKey);
    } else {
      await _recordKeyHistory('telegram', token.trim());
      await _secureStorage.write(key: _telegramTokenKey, value: token.trim());
    }
  }

  // Key history (Ahmed): old keys stay in Keychain, UI shows dates
  // only — keys are never displayed. Select by date to reuse privately.
  Future<void> _recordKeyHistory(String kind, String token) async {
    final key = 'btmu_${kind}_key_history';
    final raw = await _secureStorage.read(key: key);
    final list = raw == null ? <dynamic>[] : jsonDecode(raw) as List;
    if (list.any((e) => e is Map && e['token'] == token)) return;
    list.add({'date': DateTime.now().toIso8601String(), 'token': token});
    await _secureStorage.write(key: key, value: jsonEncode(list));
  }

  /// Dates only, newest first. No key material leaves secure storage.
  Future<List<DateTime>> keyHistoryDates(String kind) async {
    final raw = await _secureStorage.read(key: 'btmu_${kind}_key_history');
    if (raw == null) return const [];
    final list = jsonDecode(raw) as List;
    return [
      for (final e in list.reversed)
        if (e is Map) DateTime.parse(e['date'] as String)
    ];
  }

  /// Select a saved key by its date; applied invisibly as current.
  Future<bool> selectKeyByDate(String kind, DateTime date) async {
    final raw = await _secureStorage.read(key: 'btmu_${kind}_key_history');
    if (raw == null) return false;
    for (final e in jsonDecode(raw) as List) {
      if (e is Map && e['date'] == date.toIso8601String()) {
        await _secureStorage.write(
            key: kind == 'telegram' ? _telegramTokenKey : _botLinkTokenKey,
            value: e['token'] as String);
        return true;
      }
    }
    return false;
  }

  /// The download bot's token for the bot-link import (batch 2, item 4).
  /// Stored once, in the Keychain, never committed, never in prefs.
  Future<String?> getBotLinkToken() =>
      _secureStorage.read(key: _botLinkTokenKey);

  Future<void> setBotLinkToken(String? token) async {
    if (token == null || token.trim().isEmpty) {
      await _secureStorage.delete(key: _botLinkTokenKey);
    } else {
      await _recordKeyHistory('botlink', token.trim());
      await _secureStorage.write(key: _botLinkTokenKey, value: token.trim());
    }
  }

  Future<AudioSettings> loadAudioSettings() async {
    final prefs = await SharedPreferences.getInstance();
    // One-time migration (Phase 3, S-3): crossfade used to be gated behind
    // Smart Remix (`btmu_remix_enabled` + `btmu_remix_crossfade`). If the
    // new keys have never been written, seed them from the legacy values
    // so an existing user who had crossfade via Smart Remix keeps it, then
    // persist the migrated values so this runs exactly once.
    final hasNewCrossfadeKeys = prefs.containsKey(_crossfadeEnabledKey) ||
        prefs.containsKey(_crossfadeSecondsKey);
    final migratedCrossfadeEnabled = hasNewCrossfadeKeys
        ? prefs.getBool(_crossfadeEnabledKey) ?? false
        : prefs.getBool(_remixEnabledKey) ?? false;
    final migratedCrossfadeSeconds = hasNewCrossfadeKeys
        ? prefs.getDouble(_crossfadeSecondsKey) ?? 6.0
        : (prefs.getInt(_remixCrossfadeKey) ?? 6).toDouble();
    final settings = AudioSettings(
      volumeMultiplier: prefs.getDouble(_volumeMultKey) ?? 1.0,
      playbackVolume: (prefs.getDouble(_playbackVolumeKey) ?? 1.0)
          .clamp(0.0, 1.0)
          .toDouble(),
      limiterEnabled: prefs.getBool(_limiterKey) ?? true,
      normalizeVolume: prefs.getBool(_normalizeKey) ?? true,
      // Phase 3, C-3: playbackSpeed is persisted now; the native engine
      // clamps it to 0.5–2.0, so clamp on load too. Previously it always
      // reloaded as 1.0.
      playbackSpeed: (prefs.getDouble(_playbackSpeedKey) ?? 1.0)
          .clamp(0.5, 2.0)
          .toDouble(),
      eqPreset: prefs.getString(_eqPresetKey) ?? 'Balanced',
      boostOver100Enabled: prefs.getBool(_boostOver100Key) ?? false,
      crossfadeEnabled: migratedCrossfadeEnabled,
      crossfadeSeconds: migratedCrossfadeSeconds.clamp(1.0, 15.0).toDouble(),
    );
    if (!hasNewCrossfadeKeys) {
      await saveAudioSettings(settings);
    }
    return settings;
  }

  Future<void> saveAudioSettings(AudioSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_volumeMultKey, settings.volumeMultiplier);
    await prefs.setDouble(_playbackVolumeKey, settings.playbackVolume);
    await prefs.setBool(_limiterKey, settings.limiterEnabled);
    await prefs.setBool(_normalizeKey, settings.normalizeVolume);
    await prefs.setDouble(
        _playbackSpeedKey, settings.playbackSpeed.clamp(0.5, 2.0).toDouble());
    await prefs.setString(_eqPresetKey, settings.eqPreset);
    await prefs.setBool(_boostOver100Key, settings.boostOver100Enabled);
    await prefs.setBool(_crossfadeEnabledKey, settings.crossfadeEnabled);
    await prefs.setDouble(_crossfadeSecondsKey,
        settings.crossfadeSeconds.clamp(1.0, 15.0).toDouble());
  }

  Future<SmartRemixConfig> loadSmartRemixConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final modeName =
        prefs.getString(_remixModeKey) ?? SmartRemixMode.smoothMix.name;
    return SmartRemixConfig(
      mode: SmartRemixMode.values.firstWhere(
        (m) => m.name == modeName,
        orElse: () => SmartRemixMode.smoothMix,
      ),
    );
  }

  Future<void> saveSmartRemixConfig(SmartRemixConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_remixModeKey, config.mode.name);
  }

  Future<({String? trackId, int positionMs})> loadPlaybackCheckpoint() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      trackId: prefs.getString(_lastTrackIdKey),
      positionMs: prefs.getInt(_lastPositionMsKey) ?? 0,
    );
  }

  Future<void> savePlaybackCheckpoint(String trackId, int positionMs) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastTrackIdKey, trackId);
    await prefs.setInt(_lastPositionMsKey, positionMs);
  }

  /// Theme variant (v3.0.5, item 12). Stored as the variant id string;
  /// unknown/missing values fall back to Signature (never crash on a
  /// stale preference).
  Future<BttThemeVariant> getThemeVariant() async {
    final prefs = await SharedPreferences.getInstance();
    return BttThemeVariant.fromId(prefs.getString(_themeVariantKey));
  }

  Future<void> setThemeVariant(BttThemeVariant variant) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeVariantKey, variant.id);
  }

  /// File name of the user-imported custom font (v3.0.5, item 9), relative
  /// to the app's `btmu_fonts/` documents directory. Null/empty means no
  /// custom font — the built-in Plus Jakarta Sans / Manrope pairing is used.
  Future<String?> getCustomFontFileName() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(_customFontFileKey);
    if (name == null || name.trim().isEmpty) return null;
    return name.trim();
  }

  Future<void> setCustomFontFileName(String? fileName) async {
    final prefs = await SharedPreferences.getInstance();
    if (fileName == null || fileName.trim().isEmpty) {
      await prefs.remove(_customFontFileKey);
    } else {
      await prefs.setString(_customFontFileKey, fileName.trim());
    }
  }
}
