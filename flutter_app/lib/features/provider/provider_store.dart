import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;

import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/features/provider/provider_models.dart';
import 'package:btmu/features/provider/provider_service.dart';

/// Persistence for connected providers (extension + history) and
/// their credentials. Credentials: secure storage only, keyed by
/// provider row id, never DB/backup/logs.
abstract interface class ProviderStore {
  Future<List<ConnectedProvider>> list(); // history, last used first
  Future<void> upsert(ConnectedProvider provider);
  Future<void> touch(String id, int nowMs);
  Future<void> setEnabled(String id, bool enabled);
  Future<void> remove(String id); // row + credential
  Future<String?> credential(String id);
  Future<void> setCredential(String id, String? value);
}

class SqfliteProviderStore implements ProviderStore {
  final LocalDatabase _db;
  final FlutterSecureStorage _secure;
  SqfliteProviderStore(this._db, {FlutterSecureStorage? secure})
      : _secure = secure ??
            const FlutterSecureStorage(
              iOptions:
                  IOSOptions(accessibility: KeychainAccessibility.first_unlock),
            );

  String _key(String id) => 'btmu_provider_credential_$id';

  @override
  Future<List<ConnectedProvider>> list() async {
    final db = await _db.database;
    final rows = await db.query('providers',
        orderBy: 'last_used_at_ms DESC');
    return rows
        .map(ConnectedProvider.fromRow)
        .whereType<ConnectedProvider>()
        .toList();
  }

  @override
  Future<void> upsert(ConnectedProvider provider) async {
    final db = await _db.database;
    await db.insert('providers', provider.toRow(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> touch(String id, int nowMs) async {
    final db = await _db.database;
    await db.update('providers', {'last_used_at_ms': nowMs},
        where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    final db = await _db.database;
    await db.update('providers', {'enabled': enabled ? 1 : 0},
        where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<void> remove(String id) async {
    final db = await _db.database;
    await db.delete('providers', where: 'id = ?', whereArgs: [id]);
    await _secure.delete(key: _key(id));
  }

  @override
  Future<String?> credential(String id) => _secure.read(key: _key(id));

  @override
  Future<void> setCredential(String id, String? value) async {
    if (value == null || value.isEmpty) {
      await _secure.delete(key: _key(id));
    } else {
      await _secure.write(key: _key(id), value: value);
    }
  }
}

/// In-memory store for tests/goldens; same contract.
class InMemoryProviderStore implements ProviderStore {
  final Map<String, ConnectedProvider> _rows = {};
  final Map<String, String> _creds = {};
  InMemoryProviderStore([Iterable<ConnectedProvider> seed = const []]) {
    for (final p in seed) {
      _rows[p.id] = p;
    }
  }

  @override
  Future<List<ConnectedProvider>> list() async =>
      _rows.values.toList()
        ..sort((a, b) => b.lastUsedAtMs.compareTo(a.lastUsedAtMs));

  @override
  Future<void> upsert(ConnectedProvider provider) async =>
      _rows[provider.id] = provider;

  @override
  Future<void> touch(String id, int nowMs) async {
    final p = _rows[id];
    if (p != null) _rows[id] = p.copyWith(lastUsedAtMs: nowMs);
  }

  @override
  Future<void> setEnabled(String id, bool enabled) async {
    final p = _rows[id];
    if (p != null) _rows[id] = p.copyWith(enabled: enabled);
  }

  @override
  Future<void> remove(String id) async {
    _rows.remove(id);
    _creds.remove(id);
  }

  @override
  Future<String?> credential(String id) async => _creds[id];

  @override
  Future<void> setCredential(String id, String? value) async {
    if (value == null || value.isEmpty) {
      _creds.remove(id);
    } else {
      _creds[id] = value;
    }
  }
}

/// The extension surface other parts of Btmus call: connected
/// providers stay available beyond the Import screen (library
/// search, playlist match "find missing", future mods API).
class ProviderRegistry {
  final ProviderStore store;
  final ProviderService service;
  const ProviderRegistry({required this.store, required this.service});

  Future<List<ConnectedProvider>> connected({bool enabledOnly = true}) async {
    final all = await store.list();
    return enabledOnly ? all.where((p) => p.enabled).toList() : all;
  }

  /// Search every enabled search-mode provider; one provider failing
  /// never blocks the others or the core app.
  Future<Map<ConnectedProvider, ProviderItemPage>> searchAll(
      String query) async {
    final out = <ConnectedProvider, ProviderItemPage>{};
    for (final provider in await connected()) {
      if (provider.mode != ProviderMode.search) continue;
      try {
        out[provider] = await service.search(provider, query,
            credential: await store.credential(provider.id));
        await store.touch(
            provider.id, DateTime.now().millisecondsSinceEpoch);
      } catch (_) {
        // Isolated provider failure.
      }
    }
    return out;
  }
}
