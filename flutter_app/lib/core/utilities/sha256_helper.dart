import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class Sha256Helper {
  static String hashBytes(Uint8List bytes) {
    return sha256.convert(bytes).toString();
  }

  /// 4.2 performance (brief: dedup hashing off the UI thread): files
  /// under 1 MB hash inline (cheap, avoids isolate spawn cost); bigger
  /// files hash in a background [Isolate.run] so a 60 MB track never
  /// stalls a scroll or a playback animation on an A12.
  static const int isolateThresholdBytes = 1024 * 1024;

  static Future<String> hashFile(File file) async {
    final length = await file.length();
    if (length <= isolateThresholdBytes) {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString();
    }
    final path = file.path;
    return Isolate.run(() async {
      final digest = await sha256.bind(File(path).openRead()).first;
      return digest.toString();
    });
  }
}
