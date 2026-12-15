// Production storage for the Connect ID: flutter_secure_storage with the
// same iOS accessibility the app's other secrets use (first_unlock, so a
// locked-but-playing iPhone can still read its ID after first unlock).
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'connect_identity.dart';

class SecureConnectStore implements ConnectKeyValueStore {
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}
