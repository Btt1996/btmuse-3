import 'dart:convert';

import 'package:btmu/features/playlist_import/aes128.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> hex(String s) => [
      for (var i = 0; i < s.length; i += 2)
        int.parse(s.substring(i, i + 2), radix: 16)
    ];

String toHex(List<int> b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('AES-128 block (FIPS-197)', () {
    // FIPS-197 Appendix C.1: key 000102...0f, plaintext 00112233...ff,
    // ciphertext 69c4e0d86a7b0430d8cdb78070b4c55a. CBC with zero IV makes
    // the first block a raw block-cipher operation; PKCS#7 appends a
    // second (padding) block.
    final key = hex('000102030405060708090a0b0c0d0e0f');
    final pt = hex('00112233445566778899aabbccddeeff');
    final zeroIv = List<int>.filled(16, 0);

    test('encrypt matches FIPS-197 vector (first block)', () {
      final ct = aes128CbcEncrypt(pt, key, zeroIv);
      expect(ct.length, 32); // 16 data + 16 padding
      expect(toHex(ct.sublist(0, 16)), '69c4e0d86a7b0430d8cdb78070b4c55a');
    });

    test('decrypt inverts FIPS-197 vector (with padding block)', () {
      final ct = aes128CbcEncrypt(pt, key, zeroIv);
      expect(aes128CbcDecrypt(ct, key, zeroIv), pt);
    });
  });

  group('AES-128-CBC (NIST SP 800-38A F.2.1)', () {
    final key = hex('2b7e151628aed2a6abf7158809cf4f3c');
    final iv = hex('000102030405060708090a0b0c0d0e0f');
    final pt = hex('6bc1bee22e409f96e93d7e117393172a'
        'ae2d8a571e03ac9c9eb76fac45af8e51'
        '30c81c46a35ce411e5fbc1191a0a52ef'
        'f69f2445df4f9b17ad2b417be66c3710');
    final ct = hex('7649abac8119b246cee98e9b12e9197d'
        '5086cb9b507219ee95db113a917678b2'
        '73bed6b8e3c1743b7116e69e22229516'
        '3ff1caa1681fac09120eca307586e1a7');

    test('encrypt first 64 bytes match NIST CBC vector', () {
      final out = aes128CbcEncrypt(pt, key, iv);
      expect(toHex(out.sublist(0, 64)), toHex(ct));
    });

    test('decrypt of openssl-produced CBC ciphertext (PKCS#7)', () {
      // openssl enc -aes-128-cbc -K 2b7e...3c -iv 0001...0f over
      // 'Btmus HLS segment payload 0123456789abcdef!!' (44 bytes).
      final cipher = hex('c27c672c9fc9ac10e8605849cac55877'
          'fb6ea2f0730214b3b67519d6fec34391'
          '5bd92c3a697a9405792c4107e9d7bac8');
      final plain = aes128CbcDecrypt(cipher, key, iv);
      expect(
          utf8.decode(plain), 'Btmus HLS segment payload 0123456789abcdef!!');
    });
  });

  group('round trips and padding', () {
    final key = hex('603deb1015ca71be2b73aef0857d7781');
    final iv = hex('000102030405060708090a0b0c0d0e0f');

    test('empty, 1, 15, 16, 17, 1000 byte payloads round-trip', () {
      for (final n in [0, 1, 15, 16, 17, 1000]) {
        final data = List<int>.generate(n, (i) => (i * 37 + 11) & 0xff);
        final ct = aes128CbcEncrypt(data, key, iv);
        expect(ct.length % 16, 0);
        expect(aes128CbcDecrypt(ct, key, iv), data, reason: 'n=$n');
      }
    });

    test('bad padding throws FormatException', () {
      final ct = aes128CbcEncrypt(utf8.encode('hello world'), key, iv);
      final corrupted = List<int>.from(ct);
      corrupted[corrupted.length - 1] ^= 0xff;
      expect(() => aes128CbcDecrypt(corrupted, key, iv), throwsFormatException);
    });

    test('non-multiple / empty ciphertext throws FormatException', () {
      expect(() => aes128CbcDecrypt([1, 2, 3], key, iv), throwsFormatException);
      expect(() => aes128CbcDecrypt([], key, iv), throwsFormatException);
    });

    test('wrong key/IV lengths throw FormatException', () {
      expect(() => aes128CbcDecrypt(List.filled(16, 0), [1, 2], iv),
          throwsFormatException);
      expect(
          () => aes128CbcEncrypt([1], key, [1, 2, 3]), throwsFormatException);
    });
  });
}
