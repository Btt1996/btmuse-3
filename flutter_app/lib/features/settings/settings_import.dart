// Import-settings file (Ahmed, 2026-12-25): every changeable setting
// updateable through one simple JSON file/script, within app limits.
// Allowlist only — secret keys (tokens/passwords) are always rejected,
// values validated/clamped, unknown keys reported not applied.
//
// Item 19 (2026-12-25): the allowlist now covers every non-secret
// setting key that exists in settings storage (SharedPreferences +
// the Connect identity store + the native app-icon choice):
//   bool   sharbonEnabled, crossfadeEnabled, limiterEnabled,
//          normalizeVolume, boostOver100Enabled, connectShareLibrary
//   double crossfadeSeconds (1–15, the range the player honours),
//          volumeMultiplier (1–3), playbackSpeed (0.5–2),
//          playbackVolume (0–1)
//   enum   scanProvider, fontScope, themeVariant, remixMode, eqPreset
//   string userName, customFontFile, connectDeviceName
//   list   customCoverSources, youtubeProviders
//   icon   appIcon (an appIconOptions id, or "default")
// Deliberately NOT importable: secrets (Telegram/bot-link tokens, key
// history), identity (Connect permanent ID, device id — importing
// those would clone another phone's identity), and runtime state
// (last track/position, last-backup stats, import-file registry).
//
// Format:
// {"btmusSettings":1,"settings":{"scanProvider":"itunes",
//  "fontScope":"big","sharbonEnabled":true,"crossfadeEnabled":true,
//  "crossfadeSeconds":6,"volumeMultiplier":1.5,"eqPreset":"Balanced",
//  "limiterEnabled":true,"normalizeVolume":true,"playbackSpeed":1.0,
//  "themeVariant":"signature","customCoverSources":[...]}}
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../connect/connect_identity.dart';
import '../connect/connect_store.dart';
import 'app_icon_service.dart';

class SettingsImportReport {
  final List<String> applied;
  final List<String> rejected;
  const SettingsImportReport(this.applied, this.rejected);
}

class SettingsImport {
  static const scanProviderKey = 'btmu_scan_provider';
  static const importFilesKey = 'btmu_import_settings_files';

  static const _boolKeys = {
    'sharbonEnabled': 'sharbon_enabled',
    'crossfadeEnabled': 'btmu_audio_crossfade_enabled',
    'limiterEnabled': 'btmu_audio_limiter',
    'normalizeVolume': 'btmu_audio_normalize',
    'boostOver100Enabled': 'btmu_audio_boost_over_100_enabled',
  };
  static const _doubleKeys = {
    'crossfadeSeconds': ('btmu_audio_crossfade_seconds', 1.0, 15.0),
    'volumeMultiplier': ('btmu_audio_volume_mult', 1.0, 3.0),
    'playbackSpeed': ('btmu_audio_playback_speed', 0.5, 2.0),
    'playbackVolume': ('btmu_audio_playback_volume', 0.0, 1.0),
  };
  static const _enumKeys = {
    'scanProvider': (scanProviderKey, {'itunes', 'deezer', 'musicbrainz'}),
    'fontScope': ('btmus_font_scope', {'whole', 'small', 'big'}),
    'themeVariant': (
      'btmu_theme_variant',
      {'signature', 'mono', 'aurora'}
    ),
    'remixMode': (
      'btmu_remix_mode',
      {
        'smoothMix',
        'partyMix',
        'chillMix',
        'energyMix',
        'randomSmartMix',
        'arcMix',
      }
    ),
    'eqPreset': (
      'btmu_audio_eq_preset',
      {'Balanced', 'Warm Bass', 'Vocal Clarity', 'Late Night', 'Studio Bright'}
    ),
  };
  // Bounded plain strings: (prefs key, max length).
  static const _stringKeys = {
    'userName': ('btmus_user_name', 40),
    'customFontFile': ('btmu_custom_font_file', 80),
  };

  static bool _secret(String k) =>
      RegExp(r'token|password|secret|credential|api[_-]?key|private',
              caseSensitive: false)
          .hasMatch(k);

  /// Identity/state keys: real storage keys, but never settings.
  static const _neverImport = {
    'connectId',
    'connectDeviceId',
    'btmu_connect_id',
    'btmu_connect_device_id',
    'lastTrackId',
    'lastPositionMs',
  };

  static Future<SettingsImportReport> applyJson(String text,
      {String fileName = 'settings.json'}) async {
    final decoded = jsonDecode(text);
    if (decoded is! Map || decoded['btmusSettings'] != 1) {
      throw const FormatException(
          'Not a Btmus settings file (btmusSettings:1)');
    }
    final settings = decoded['settings'];
    if (settings is! Map)
      throw const FormatException('settings object missing');
    final prefs = await SharedPreferences.getInstance();
    final applied = <String>[], rejected = <String>[];
    for (final e in settings.entries) {
      final k = '${e.key}', v = e.value;
      if (_secret(k)) {
        rejected.add('$k (secret, never imported)');
        continue;
      }
      if (_neverImport.contains(k)) {
        rejected.add('$k (identity/state, never imported)');
        continue;
      }
      if (_boolKeys.containsKey(k) && v is bool) {
        await prefs.setBool(_boolKeys[k]!, v);
        applied.add(k);
      } else if (_doubleKeys.containsKey(k) && v is num) {
        final (pref, lo, hi) = _doubleKeys[k]!;
        await prefs.setDouble(pref, v.toDouble().clamp(lo, hi));
        applied.add(k);
      } else if (_enumKeys.containsKey(k) &&
          v is String &&
          _enumKeys[k]!.$2.contains(v)) {
        await prefs.setString(_enumKeys[k]!.$1, v);
        applied.add(k);
      } else if (_stringKeys.containsKey(k) &&
          v is String &&
          v.trim().isNotEmpty &&
          v.length <= _stringKeys[k]!.$2 &&
          // A font file name, never a path out of btmu_fonts/.
          !v.contains('/') &&
          !v.contains(r'\')) {
        await prefs.setString(_stringKeys[k]!.$1, v.trim());
        applied.add(k);
      } else if (k == 'connectShareLibrary' && v is bool) {
        await ConnectIdentity(SecureConnectStore()).saveShareLibrary(v);
        applied.add(k);
      } else if (k == 'connectDeviceName' &&
          v is String &&
          v.trim().isNotEmpty &&
          v.length <= 40) {
        await ConnectIdentity(SecureConnectStore()).saveDeviceName(v);
        applied.add(k);
      } else if (k == 'appIcon' && v is String) {
        final result =
            await AppIconService().setIcon(v == 'default' ? null : v);
        if (result.isSuccess) {
          applied.add(k);
        } else {
          rejected.add('$k (${result.errorMessage})');
        }
      } else if (k == 'customCoverSources' && v is List) {
        await prefs.setString('btmu_custom_cover_sources_v1', jsonEncode(v));
        applied.add(k);
      } else if (k == 'youtubeProviders' && v is List) {
        // [{name, endpoint}] — endpoints must be http(s) URLs; the
        // YouTube screen tries them in order. Cap the list.
        final clean = <Map<String, String>>[];
        for (final entry in v.take(20)) {
          if (entry is! Map) continue;
          final endpoint = '${entry['endpoint'] ?? ''}'.trim();
          final uri = Uri.tryParse(endpoint);
          if (uri == null ||
              (uri.scheme != 'https' && uri.scheme != 'http') ||
              uri.host.isEmpty) {
            continue;
          }
          clean.add({
            'name': '${entry['name'] ?? uri.host}',
            'endpoint': endpoint,
          });
        }
        if (clean.isEmpty) {
          rejected.add('$k (no valid provider endpoints)');
        } else {
          await prefs.setString('btmu_youtube_providers', jsonEncode(clean));
          applied.add(k);
        }
      } else {
        rejected.add(k);
      }
    }
    // Remember selected import-settings files so .btmu backup carries them.
    final files = prefs.getStringList(importFilesKey) ?? [];
    if (!files.contains(fileName)) {
      await prefs.setStringList(importFilesKey, [...files, fileName]);
    }
    await prefs.setString('btmu_import_settings_file_$fileName', text);
    return SettingsImportReport(applied, rejected);
  }

  /// Selected import-settings scripts/files for .btmu backup manifest.
  static Future<List<Map<String, String>>> selectedFilesForBackup() async {
    final prefs = await SharedPreferences.getInstance();
    return [
      for (final name in prefs.getStringList(importFilesKey) ?? <String>[])
        if (prefs.getString('btmu_import_settings_file_$name') != null)
          {
            'name': name,
            'content': prefs.getString('btmu_import_settings_file_$name')!
          }
    ];
  }
}
