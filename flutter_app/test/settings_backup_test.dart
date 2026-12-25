import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:btmu/features/backup/btmu_encryption.dart';
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/settings/settings_import.dart';

void main() {
  test('encrypted .btmu roundtrip PIN + recovery, wrong PIN fails', () async {
    final plain = Uint8List.fromList(utf8.encode('songs+lists+settings'));
    final enc = await BtmuEncryption.encrypt(plain,
        code: '1234', recoverySecret: 'recovery-secret-xyz');
    expect(utf8.decode(enc.sublist(0, 8)), 'BTMUENC1');
    expect(await BtmuEncryption.decrypt(enc, code: '1234'), plain);
    expect(
        await BtmuEncryption.decrypt(enc,
            recoverySecret: 'recovery-secret-xyz'),
        plain);
    expect(() => BtmuEncryption.decrypt(enc, code: '9999'), throwsA(anything));
  });

  test('settings import allowlist, clamp, secret rejected', () async {
    SharedPreferences.setMockInitialValues({});
    final r = await SettingsImport.applyJson(jsonEncode({
      'btmusSettings': 1,
      'settings': {
        'scanProvider': 'itunes',
        'fontScope': 'big',
        'volumeMultiplier': 9,
        'telegramToken': 'nope',
        'unknownThing': 1,
      }
    }));
    expect(r.applied,
        containsAll(['scanProvider', 'fontScope', 'volumeMultiplier']));
    expect(r.rejected.length, 2);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('btmu_scan_provider'), 'itunes');
    expect(prefs.getDouble('btmu_audio_volume_mult'), 3.0);
    expect((await SettingsImport.selectedFilesForBackup()).length, 1);
  });

  test('encryption helpers: magic sniff + recovery secret shape', () {
    expect(BtmuEncryption.isEncrypted(utf8.encode('BTMUENC1rest')), isTrue);
    expect(BtmuEncryption.isEncrypted(utf8.encode('PK\x03\x04zip')), isFalse);
    expect(BtmuEncryption.isEncrypted(const [1, 2]), isFalse);
    final secret = BtmuEncryption.generateRecoverySecret();
    expect(secret, matches(RegExp(r'^[A-Z2-9]{5}(-[A-Z2-9]{5}){3}$')));
    expect(BtmuEncryption.generateRecoverySecret(), isNot(secret));
  });

  test('settings import covers every non-secret setting (item 19)',
      () async {
    SharedPreferences.setMockInitialValues({});
    final r = await SettingsImport.applyJson(
        jsonEncode({
          'btmusSettings': 1,
          'settings': {
            'boostOver100Enabled': true,
            'themeVariant': 'aurora',
            'remixMode': 'arcMix',
            'eqPreset': 'Warm Bass',
            'userName': 'Ahmed',
            'crossfadeSeconds': 99,
            'youtubeProviders': [
              {'name': 'mine', 'endpoint': 'https://example.com/yt'},
              {'name': 'bad', 'endpoint': 'file:///etc/passwd'},
            ],
            'connectId': 'BT-XXXX',
            'telegramToken': 'nope',
            'themeVariantBad': 'sea',
          }
        }),
        fileName: 'all.json');
    expect(
        r.applied,
        containsAll([
          'boostOver100Enabled',
          'themeVariant',
          'remixMode',
          'eqPreset',
          'userName',
          'crossfadeSeconds',
          'youtubeProviders',
        ]));
    expect(r.rejected.length, 3);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('btmu_audio_boost_over_100_enabled'), isTrue);
    expect(prefs.getString('btmu_theme_variant'), 'aurora');
    expect(prefs.getDouble('btmu_audio_crossfade_seconds'), 15.0);
    expect(prefs.getString('btmu_youtube_providers'),
        contains('example.com'));
    expect(prefs.getString('btmu_youtube_providers'),
        isNot(contains('file://')));
  });

  test('provider error surfaces real server text (item 40)', () {
    final text = describeProviderError(Exception(
        'btmus-vk-provider.example answered HTTP 502. '
        'Server said: VK did not return your user id'));
    expect(text, contains('HTTP 502'));
    expect(text, contains('Retry'));
    expect(text, contains('Server said: VK did not return your user id'));
    final long = describeProviderError(
        Exception('h answered HTTP 500. Server said: ${'x' * 400}'));
    expect(long.length, lessThan(500));
  });
}
