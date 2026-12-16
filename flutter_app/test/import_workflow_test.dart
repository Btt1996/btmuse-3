import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/core/utilities/audio_validator.dart';

// 3.2: the DirectUrl/RSS, VK and SoundCloud groups left with the
// deleted X2 providers. The container checks guard every import
// that remains (files, Telegram, own video, phone transfer).

void main() {
  group('AudioValidator container checks', () {
    test('Accepts valid ID3 MP3, FLAC, WAV, OGG, and M4A magic headers', () {
      expect(
        AudioValidator.inspectMagicBytes(
          Uint8List.fromList([0x49, 0x44, 0x33, 0x04, 0, 0, 0, 0]),
        ).format,
        AudioFormatType.mp3,
      );
      expect(
        AudioValidator.inspectMagicBytes(
          Uint8List.fromList([0x66, 0x4C, 0x61, 0x43, 0, 0, 0, 0]),
        ).format,
        AudioFormatType.flac,
      );
      expect(
        AudioValidator.inspectMagicBytes(
          Uint8List.fromList([
            0x52,
            0x49,
            0x46,
            0x46,
            0,
            0,
            0,
            0,
            0x57,
            0x41,
            0x56,
            0x45,
          ]),
        ).format,
        AudioFormatType.wav,
      );
      expect(
        AudioValidator.inspectMagicBytes(
          Uint8List.fromList([0x4F, 0x67, 0x67, 0x53, 0, 0, 0, 0]),
        ).format,
        AudioFormatType.ogg,
      );
      expect(
        AudioValidator.inspectMagicBytes(
          Uint8List.fromList([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70]),
        ).format,
        AudioFormatType.m4a,
      );
    });

    test('Rejects HTML/XML/JSON payloads disguised with .mp3 extension', () {
      final html = Uint8List.fromList(
        utf8.encode('<!DOCTYPE html><html>Error 403</html>'),
      );
      final res = AudioValidator.inspectMagicBytes(html, fileName: 'fake.mp3');
      expect(res.isValid, isFalse);
      expect(res.reason, contains('HTML'));
    });
  });
}
