// Encrypted .btmu envelope (Ahmed, 2026-12-25).
//
// One .btmu file (songs + playlists/lists + settings + selected
// import-settings files, see BtmuArchiveService manifest) can be
// encrypted with a 4-digit code for iCloud/Drive backup.
//
// HONEST SECURITY: a 4-digit code has only 10,000 possibilities.
// PBKDF2-HMAC-SHA256 (210k iterations, random salt) slows guessing,
// and AES-256-GCM (cryptography package, no home-rolled cipher)
// protects the data, but a stolen file can still be brute-forced
// offline. It stops casual access, not a determined attacker.
// Offer a longer code in UI where possible.
//
// Recovery: a random 256-bit data key (DEK) encrypts the archive.
// The DEK is wrapped twice: once by the 4-digit-code KEK, and
// optionally by a recovery secret. "Save passkey unlock" design:
// register a platform passkey and, where the platform exposes PRF
// output, derive the recovery KEK from it; where PRF is unavailable
// (current Flutter/iOS route), show a one-time recovery code to save
// in the user's password manager / passkey notes. Never store the
// code, DEK or recovery secret in the backup or in prefs.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class BtmuEncryption {
  /// File magic: first 8 bytes of every encrypted .btmu.
  static const magic = 'BTMUENC1';

  /// True when [head] (first bytes of a file) is an encrypted .btmu.
  static bool isEncrypted(List<int> head) =>
      head.length >= 8 &&
      String.fromCharCodes(head.sublist(0, 8)) == magic;

  /// One-time recovery secret to save in a password manager /
  /// passkey notes. Platform passkey (PRF) unlock is not available
  /// in this build, so this code is the honest second unlock —
  /// shown once, never stored by the app.
  static String generateRecoverySecret() {
    const alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final r = Random.secure();
    final chars = List.generate(
        20, (_) => alphabet[r.nextInt(alphabet.length)]);
    return [
      for (var i = 0; i < 20; i += 5) chars.sublist(i, i + 5).join()
    ].join('-');
  }

  static final _aes = AesGcm.with256bits();
  static const iterations = 210000;

  static Future<SecretKey> _kek(String secret, List<int> salt) =>
      Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256)
          .deriveKeyFromPassword(password: secret, nonce: salt);

  static List<int> _rand(int n) {
    final r = Random.secure();
    return List.generate(n, (_) => r.nextInt(256));
  }

  /// Encrypt [plain] .btmu bytes. [code] must be 4 digits (longer
  /// allowed). [recoverySecret] optional passkey/recovery unlock.
  static Future<Uint8List> encrypt(Uint8List plain,
      {required String code, String? recoverySecret}) async {
    if (!RegExp(r'^\d{4,}$').hasMatch(code)) {
      throw const FormatException('Code must be at least 4 digits');
    }
    final dek = await _aes.newSecretKey();
    final dekBytes = await dek.extractBytes();
    final body = await _aes.encrypt(plain, secretKey: dek);
    Future<Map<String, String>> wrap(String secret) async {
      final salt = _rand(16);
      final box =
          await _aes.encrypt(dekBytes, secretKey: await _kek(secret, salt));
      return {
        'salt': base64Encode(salt),
        'nonce': base64Encode(box.nonce),
        'wrapped': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      };
    }

    final header = {
      'btmuEncrypted': 1,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'cipher': 'AES-256-GCM',
      'pinWrap': await wrap(code),
      if (recoverySecret != null) 'recoveryWrap': await wrap(recoverySecret),
      'nonce': base64Encode(body.nonce),
      'mac': base64Encode(body.mac.bytes),
    };
    final hb = utf8.encode(jsonEncode(header));
    final out = BytesBuilder()
      ..add(utf8.encode(magic))
      ..add((ByteData(4)..setUint32(0, hb.length)).buffer.asUint8List())
      ..add(hb)
      ..add(body.cipherText);
    return out.toBytes();
  }

  static Future<Uint8List> decrypt(Uint8List data,
      {String? code, String? recoverySecret}) async {
    if (data.length < 12 || !isEncrypted(data)) {
      throw const FormatException('Not an encrypted .btmu file');
    }
    final hlen = ByteData.sublistView(data, 8, 12).getUint32(0);
    final header = jsonDecode(utf8.decode(data.sublist(12, 12 + hlen))) as Map;
    final wrap =
        (code != null ? header['pinWrap'] : header['recoveryWrap']) as Map?;
    final secret = code ?? recoverySecret;
    if (wrap == null || secret == null) {
      throw const FormatException('No unlock method for this backup');
    }
    final kek = await _kek(secret, base64Decode(wrap['salt'] as String));
    final dekBytes = await _aes.decrypt(
      SecretBox(base64Decode(wrap['wrapped'] as String),
          nonce: base64Decode(wrap['nonce'] as String),
          mac: Mac(base64Decode(wrap['mac'] as String))),
      secretKey: kek,
    );
    final plain = await _aes.decrypt(
      SecretBox(data.sublist(12 + hlen),
          nonce: base64Decode(header['nonce'] as String),
          mac: Mac(base64Decode(header['mac'] as String))),
      secretKey: SecretKey(dekBytes),
    );
    return Uint8List.fromList(plain);
  }
}
