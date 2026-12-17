import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/backup/backup_service.dart';
import 'package:btmu/features/backup/btmu_archive_service.dart';

// Fakes extend the real repositories and override only the methods
// BtmuArchiveService calls (same pattern as backup_service_test.dart),
// so no sqflite database is ever opened.
class _FakeLibraryRepository extends LibraryRepository {
  final List<Track> tracks;
  _FakeLibraryRepository([List<Track> initial = const []])
      : tracks = List<Track>.of(initial),
        super(LocalDatabase.instance);

  @override
  Future<List<Track>> getAllTracks({
    String? query,
    bool favoritesOnly = false,
  }) async =>
      List<Track>.of(tracks);

  @override
  Future<void> insertTrack(Track track) async => tracks.add(track);

  @override
  Future<void> deleteTrack(Track track) async =>
      tracks.removeWhere((t) => t.id == track.id);
}

/// Throws on the Nth insert, to prove commit rollback.
class _FailingInsertLibraryRepository extends _FakeLibraryRepository {
  final int failOnInsert;
  var _inserts = 0;
  _FailingInsertLibraryRepository({required this.failOnInsert});

  @override
  Future<void> insertTrack(Track track) async {
    _inserts++;
    if (_inserts >= failOnInsert) {
      throw StateError('simulated insert failure');
    }
    await super.insertTrack(track);
  }
}

class _FakePlaylistRepository extends PlaylistRepository {
  final List<Playlist> stored;
  var _nextId = 1;
  _FakePlaylistRepository([List<Playlist> initial = const []])
      : stored = List<Playlist>.of(initial),
        super(LocalDatabase.instance);

  @override
  Future<List<Playlist>> getAllPlaylists() async => List<Playlist>.of(stored);

  @override
  Future<Playlist> createPlaylist({
    required String name,
    String description = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = Playlist(
      id: 'pl-${_nextId++}',
      name: name,
      description: description,
      createdAtMs: now,
      updatedAtMs: now,
    );
    stored.add(playlist);
    return playlist;
  }

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    final index = stored.indexWhere((pl) => pl.id == playlistId);
    if (index < 0) return;
    final playlist = stored[index];
    if (playlist.trackIds.contains(trackId)) return;
    stored[index] = playlist.copyWith(
      trackIds: [...playlist.trackIds, trackId],
    );
  }

  @override
  Future<void> deletePlaylist(String playlistId) async =>
      stored.removeWhere((pl) => pl.id == playlistId);
}

List<int> _bytes(int length, int seed) {
  final random = Random(seed);
  return List<int>.generate(length, (_) => random.nextInt(256));
}

String _shaOf(List<int> bytes) => sha256.convert(bytes).toString();

Future<String> _shaOfFile(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

void main() {
  late Directory root;
  late Directory sourceAudio;
  late Directory sourceArtwork;
  late Directory destAudio;
  late Directory destArtwork;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('btmu_archive_test_');
    sourceAudio = Directory(p.join(root.path, 'source', 'audio'));
    sourceArtwork = Directory(p.join(root.path, 'source', 'artwork'));
    destAudio = Directory(p.join(root.path, 'dest', 'audio'));
    destArtwork = Directory(p.join(root.path, 'dest', 'artwork'));
    for (final dir in [sourceAudio, sourceArtwork, destAudio, destArtwork]) {
      await dir.create(recursive: true);
    }
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  /// Writes a real audio file (and optional artwork) and returns the
  /// Track row describing it.
  Future<Track> makeTrack({
    required String id,
    required String title,
    String artist = 'Nova',
    int size = 4096,
    int seed = 1,
    bool withArtwork = false,
    bool isFavorite = false,
    int playCount = 0,
    String? storedSha,
  }) async {
    final bytes = _bytes(size, seed);
    final file = File(p.join(sourceAudio.path, '$id.mp3'));
    await file.writeAsBytes(bytes);
    String? artworkPath;
    if (withArtwork) {
      final art = File(p.join(sourceArtwork.path, '$id.jpg'));
      await art.writeAsBytes(_bytes(512, seed + 100));
      artworkPath = art.path;
    }
    return Track(
      id: id,
      title: title,
      artist: artist,
      album: 'Album $id',
      genre: 'Electronic',
      durationSeconds: 213,
      localFilePath: file.path,
      artworkPath: artworkPath,
      format: 'mp3',
      fileSizeBytes: size,
      sha256: storedSha ?? _shaOf(bytes),
      sourceProvider: 'local_file',
      isFavorite: isFavorite,
      playCount: playCount,
      lastPlayedAtMs: 1700000001000,
      addedAtMs: 1700000000000,
      bpm: 122.5,
      energyScore: 0.75,
    );
  }

  BtmuArchiveService sourceService({
    required List<Track> tracks,
    List<Playlist> playlists = const [],
    Map<String, Object?> Function()? settingsProvider,
    Future<int?> Function()? freeSpaceBytesProvider,
  }) {
    return BtmuArchiveService(
      library: _FakeLibraryRepository(tracks),
      playlists: _FakePlaylistRepository(playlists),
      audioDirectory: sourceAudio,
      artworkDirectory: sourceArtwork,
      settingsProvider: settingsProvider,
      freeSpaceBytesProvider: freeSpaceBytesProvider,
    );
  }

  BtmuArchiveService destService(
    _FakeLibraryRepository library,
    _FakePlaylistRepository playlists,
  ) {
    return BtmuArchiveService(
      library: library,
      playlists: playlists,
      audioDirectory: destAudio,
      artworkDirectory: destArtwork,
    );
  }

  File backupFile([String name = 'backup.btmu']) =>
      File(p.join(root.path, name));

  group('round-trip', () {
    test('export then restore into a fresh library is byte-identical',
        () async {
      final t1 = await makeTrack(
        id: 't1',
        title: 'Skyline',
        seed: 11,
        withArtwork: true,
        isFavorite: true,
        playCount: 7,
      );
      final t2 = await makeTrack(id: 't2', title: 'Midnight', seed: 22);
      const playlist = Playlist(
        id: 'pl-src',
        name: 'Favourites',
        description: 'best of',
        createdAtMs: 1,
        updatedAtMs: 2,
        trackIds: ['t2', 't1'],
      );
      final dest = backupFile();
      final progress = <double>[];
      await sourceService(tracks: [t1, t2], playlists: [playlist]).exportToFile(
        dest,
        onProgress: (fraction, label) => progress.add(fraction),
      );
      expect(await dest.exists(), isTrue);
      expect(progress.last, 1.0);
      expect(await BtmuArchiveService.isArchiveBackup(dest), isTrue);

      // Manifest is the first entry and audio is stored, not deflated.
      final archive = ZipDecoder().decodeBuffer(InputFileStream(dest.path));
      expect(archive.files.first.name, 'manifest.json');
      final audioEntry =
          archive.files.firstWhere((f) => f.name == 'audio/t1.mp3');
      expect(audioEntry.compressionType, ArchiveFile.STORE);
      expect(
        archive.files.map((f) => f.name),
        containsAll(['audio/t2.mp3', 'artwork/t1.jpg']),
      );

      final library = _FakeLibraryRepository();
      final playlists = _FakePlaylistRepository();
      final service = destService(library, playlists);

      final preview = await service.inspect(dest);
      expect(preview.trackCount, 2);
      expect(preview.playlistCount, 1);
      expect(preview.newTrackCount, 2);
      expect(preview.alreadyInLibraryCount, 0);
      expect(preview.appVersion, '4.0.0');
      expect(preview.createdAt, isNotNull);
      expect(preview.totalBytes, 4096 + 4096 + 512);
      // Inspect writes nothing.
      expect(library.tracks, isEmpty);
      expect(await destAudio.list().toList(), isEmpty);

      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 2);
      expect(report.alreadyInLibrary, 0);
      expect(report.playlistsCreated, 1);
      expect(report.playlistsSkipped, 0);
      expect(report.summary, contains('2 songs restored'));

      expect(library.tracks, hasLength(2));
      for (final source in [t1, t2]) {
        final restored =
            library.tracks.firstWhere((t) => t.title == source.title);
        expect(restored.id, isNot(source.id));
        expect(
          await _shaOfFile(File(restored.localFilePath)),
          source.sha256,
          reason: 'restored audio must be byte-identical',
        );
        expect(restored.artist, source.artist);
        expect(restored.album, source.album);
        expect(restored.isFavorite, source.isFavorite);
        expect(restored.playCount, source.playCount);
        expect(restored.bpm, source.bpm);
        expect(p.dirname(restored.localFilePath), destAudio.path);
      }
      final restoredT1 = library.tracks.firstWhere((t) => t.title == 'Skyline');
      expect(restoredT1.artworkPath, isNotNull);
      expect(
        await _shaOfFile(File(restoredT1.artworkPath!)),
        await _shaOfFile(File(t1.artworkPath!)),
      );

      expect(playlists.stored, hasLength(1));
      final restoredPlaylist = playlists.stored.single;
      expect(restoredPlaylist.name, 'Favourites');
      expect(restoredPlaylist.description, 'best of');
      // Membership resolved to the NEW track ids, order preserved.
      final byTitle = {for (final t in library.tracks) t.title: t.id};
      expect(
        restoredPlaylist.trackIds,
        [byTitle['Midnight'], byTitle['Skyline']],
      );

      // No staging leftovers beside the audio directory.
      final siblings = await destAudio.parent.list().toList();
      expect(
        siblings.where((e) => p.basename(e.path).contains('staging')),
        isEmpty,
      );
    });

    test('second restore adds 0 and skips the playlist', () async {
      final t1 = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      const playlist = Playlist(
        id: 'pl-src',
        name: 'Mix',
        createdAtMs: 1,
        updatedAtMs: 2,
        trackIds: ['t1'],
      );
      final dest = backupFile();
      await sourceService(tracks: [t1], playlists: [playlist])
          .exportToFile(dest);

      final library = _FakeLibraryRepository();
      final playlists = _FakePlaylistRepository();
      final service = destService(library, playlists);
      await service.restore(dest, confirm: true);

      final preview = await service.inspect(dest);
      expect(preview.newTrackCount, 0);
      expect(preview.alreadyInLibraryCount, 1);

      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 0);
      expect(report.alreadyInLibrary, 1);
      expect(report.playlistsCreated, 0);
      expect(report.playlistsSkipped, 1);
      expect(library.tracks, hasLength(1));
      expect(playlists.stored, hasLength(1));
    });

    test('same title with a different hash is kept as a second song', () async {
      final original = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      final dest = backupFile();
      await sourceService(tracks: [original]).exportToFile(dest);

      // Destination already has a different recording with the same title.
      final otherBytes = _bytes(4096, 99);
      final otherFile = File(p.join(destAudio.path, 'existing.mp3'));
      await otherFile.writeAsBytes(otherBytes);
      final existing = Track(
        id: 'existing',
        title: 'Skyline',
        artist: 'Nova',
        album: 'Single',
        durationSeconds: 200,
        localFilePath: otherFile.path,
        format: 'mp3',
        fileSizeBytes: otherBytes.length,
        sha256: _shaOf(otherBytes),
        sourceProvider: 'local_file',
        addedAtMs: 1,
      );
      final library = _FakeLibraryRepository([existing]);
      final service = destService(library, _FakePlaylistRepository());

      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 1);
      expect(library.tracks, hasLength(2));
      // The pre-existing file was not overwritten.
      expect(await _shaOfFile(otherFile), _shaOf(otherBytes));
    });

    test('large-ish 8 MB file streams through a round-trip', () async {
      final big = await makeTrack(
        id: 'big',
        title: 'Long Mix',
        size: 8 * 1024 * 1024,
        seed: 7,
      );
      final dest = backupFile();
      await sourceService(tracks: [big]).exportToFile(dest);

      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 1);
      expect(
        await _shaOfFile(File(library.tracks.single.localFilePath)),
        big.sha256,
      );
    });

    test('empty library exports and restores cleanly', () async {
      final dest = backupFile();
      await sourceService(tracks: const []).exportToFile(dest);
      expect(await BtmuArchiveService.isArchiveBackup(dest), isTrue);
      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      final preview = await service.inspect(dest);
      expect(preview.trackCount, 0);
      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 0);
    });

    test('missing stored hash is computed from the file at export', () async {
      final track = await makeTrack(
        id: 't1',
        title: 'No Hash',
        seed: 5,
        storedSha: '',
      );
      final dest = backupFile();
      await sourceService(tracks: [track]).exportToFile(dest);
      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      await service.restore(dest, confirm: true);
      expect(
        library.tracks.single.sha256,
        await _shaOfFile(File(track.localFilePath)),
      );
    });
  });

  group('export guards', () {
    test('estimate reports missing files and export fails before writing',
        () async {
      final present = await makeTrack(id: 't1', title: 'Here', seed: 11);
      final missing = Track(
        id: 'gone',
        title: 'Gone Song',
        artist: 'Nova',
        album: 'Single',
        durationSeconds: 100,
        localFilePath: p.join(sourceAudio.path, 'gone.mp3'),
        format: 'mp3',
        fileSizeBytes: 1234,
        sha256: _shaOf(_bytes(10, 1)),
        sourceProvider: 'local_file',
        addedAtMs: 1,
      );
      final service = sourceService(tracks: [present, missing]);
      final estimate = await service.estimate();
      expect(estimate.trackCount, 2);
      expect(estimate.missingFileCount, 1);
      expect(estimate.totalBytes, 4096 + 1234);

      final dest = backupFile();
      await expectLater(
        service.exportToFile(dest),
        throwsA(
          isA<BackupError>().having(
            (e) => e.message,
            'message',
            contains('1 song is missing'),
          ),
        ),
      );
      expect(await dest.exists(), isFalse);
    });

    test('insufficient free space fails before writing', () async {
      final track = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      final service = sourceService(
        tracks: [track],
        freeSpaceBytesProvider: () async => 1024,
      );
      final dest = backupFile();
      await expectLater(
        service.exportToFile(dest),
        throwsA(
          isA<BackupError>().having(
            (e) => e.message,
            'message',
            contains('Not enough free space'),
          ),
        ),
      );
      expect(await dest.exists(), isFalse);
    });

    test('cancel during export deletes the partial and leaves no file',
        () async {
      final tracks = [
        for (var i = 0; i < 5; i++)
          await makeTrack(id: 't$i', title: 'Song $i', seed: 20 + i),
      ];
      final dest = backupFile();
      final token = BtmuCancelToken();
      var progressCalls = 0;
      await expectLater(
        sourceService(tracks: tracks).exportToFile(
          dest,
          cancelToken: token,
          onProgress: (fraction, label) {
            progressCalls++;
            if (progressCalls == 2) token.cancel();
          },
        ),
        throwsA(isA<BtmuBackupCancelled>()),
      );
      expect(await dest.exists(), isFalse);
      final leftovers = await root
          .list()
          .where((e) => p.basename(e.path).contains('partial'))
          .toList();
      expect(leftovers, isEmpty);
      // Originals untouched.
      for (final track in tracks) {
        expect(await File(track.localFilePath).exists(), isTrue);
      }
    });

    test('secret-looking settings keys never reach the manifest', () async {
      final track = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      final dest = backupFile();
      await sourceService(
        tracks: [track],
        settingsProvider: () => {
          'theme': 'dark',
          'apiToken': 'tok-123',
          'password': 'hunter2',
          'providerSecret': 'shh',
          'encryptionKey': 'abc',
          'credentials': {'user': 'x'},
          'nested': {'volume': 3, 'refresh_token': 'tok-456'},
        },
      ).exportToFile(dest);

      final archive = ZipDecoder().decodeBuffer(InputFileStream(dest.path));
      final manifestEntry =
          archive.files.firstWhere((f) => f.name == 'manifest.json');
      final manifestText = utf8.decode(manifestEntry.content as List<int>);
      expect(manifestText, isNot(contains('tok-123')));
      expect(manifestText, isNot(contains('hunter2')));
      expect(manifestText, isNot(contains('shh')));
      expect(manifestText, isNot(contains('tok-456')));
      final manifest = jsonDecode(manifestText) as Map<String, dynamic>;
      expect(manifest['btmusBackup'], 2);
      expect(manifest['settings'], {
        'theme': 'dark',
        'nested': {'volume': 3},
      });

      // And restore hands back only the sanitized settings.
      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      final report = await service.restore(dest, confirm: true);
      expect(report.restoredSettings, {
        'theme': 'dark',
        'nested': {'volume': 3},
      });
    });
  });

  group('restore guards', () {
    Future<File> exportedTwo() async {
      final t1 = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      final t2 = await makeTrack(id: 't2', title: 'Midnight', seed: 22);
      final dest = backupFile();
      await sourceService(tracks: [t1, t2]).exportToFile(dest);
      return dest;
    }

    test('restore without confirm writes nothing', () async {
      final dest = await exportedTwo();
      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      await expectLater(
        service.restore(dest),
        throwsA(isA<BackupError>()),
      );
      expect(library.tracks, isEmpty);
      expect(await destAudio.list().toList(), isEmpty);
    });

    test('one corrupt audio byte fails restore, library intact', () async {
      // Distinctive stored pattern so we can flip a byte inside the
      // audio entry of the archive file itself.
      final pattern = List<int>.generate(8192, (i) => (i * 7 + 3) % 251);
      final file = File(p.join(sourceAudio.path, 't1.mp3'));
      await file.writeAsBytes(pattern);
      final track = Track(
        id: 't1',
        title: 'Skyline',
        artist: 'Nova',
        album: 'Single',
        durationSeconds: 100,
        localFilePath: file.path,
        format: 'mp3',
        fileSizeBytes: pattern.length,
        sha256: _shaOf(pattern),
        sourceProvider: 'local_file',
        addedAtMs: 1,
      );
      final dest = backupFile();
      await sourceService(tracks: [track]).exportToFile(dest);

      final archiveBytes = await dest.readAsBytes();
      final marker = pattern.sublist(100, 140);
      var offset = -1;
      outer:
      for (var i = 0; i + marker.length <= archiveBytes.length; i++) {
        for (var j = 0; j < marker.length; j++) {
          if (archiveBytes[i + j] != marker[j]) continue outer;
        }
        offset = i;
        break;
      }
      expect(offset, greaterThanOrEqualTo(0),
          reason: 'stored audio must be findable in the archive');
      archiveBytes[offset + 10] ^= 0xFF;
      final corrupt = backupFile('corrupt.btmu');
      await corrupt.writeAsBytes(archiveBytes);

      final library = _FakeLibraryRepository();
      final playlists = _FakePlaylistRepository();
      final service = destService(library, playlists);
      await expectLater(
        service.restore(corrupt, confirm: true),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('integrity check'),
          ),
        ),
      );
      expect(library.tracks, isEmpty);
      expect(playlists.stored, isEmpty);
      expect(await destAudio.list().toList(), isEmpty);
      final siblings = await destAudio.parent.list().toList();
      expect(
        siblings.where((e) => p.basename(e.path).contains('staging')),
        isEmpty,
      );
    });

    test('traversal entry is rejected before anything is written', () async {
      final manifest = jsonEncode({
        'btmusBackup': 2,
        'createdAt': '2026-12-17T00:00:00.000Z',
        'appVersion': '4.0.0',
        'counts': {'tracks': 0, 'playlists': 0},
        'totalBytes': 0,
        'tracks': <Object?>[],
        'playlists': <Object?>[],
        'settings': <String, Object?>{},
      });
      final evil = backupFile('evil.btmu');
      final encoder = ZipFileEncoder()..create(evil.path);
      encoder.addArchiveFile(
        ArchiveFile.string('manifest.json', manifest),
      );
      encoder.addArchiveFile(
        ArchiveFile('../evil.mp3', 4, [1, 2, 3, 4])..compress = false,
      );
      await encoder.close();

      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      await expectLater(
        service.inspect(evil),
        throwsA(isA<BackupFormatException>()),
      );
      await expectLater(
        service.restore(evil, confirm: true),
        throwsA(isA<BackupFormatException>()),
      );
      expect(library.tracks, isEmpty);
      expect(await File(p.join(root.path, 'evil.mp3')).exists(), isFalse);
      expect(
        await File(p.join(destAudio.parent.path, 'evil.mp3')).exists(),
        isFalse,
      );
    });

    test('duplicate entry names are rejected', () async {
      final manifest = jsonEncode({
        'btmusBackup': 2,
        'createdAt': '2026-12-17T00:00:00.000Z',
        'appVersion': '4.0.0',
        'counts': {'tracks': 0, 'playlists': 0},
        'totalBytes': 0,
        'tracks': <Object?>[],
        'playlists': <Object?>[],
        'settings': <String, Object?>{},
      });
      final dup = backupFile('dup.btmu');
      final encoder = ZipFileEncoder()..create(dup.path);
      encoder.addArchiveFile(ArchiveFile.string('manifest.json', manifest));
      encoder.addArchiveFile(
        ArchiveFile('audio/x.mp3', 3, [1, 2, 3])..compress = false,
      );
      encoder.addArchiveFile(
        ArchiveFile('audio/x.mp3', 3, [4, 5, 6])..compress = false,
      );
      await encoder.close();

      final service =
          destService(_FakeLibraryRepository(), _FakePlaylistRepository());
      await expectLater(
        service.inspect(dup),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('duplicate'),
          ),
        ),
      );
    });

    test('preview counts new vs already by hash', () async {
      final dest = await exportedTwo();
      // Destination already has t1 (same hash), not t2.
      final t1Bytes = _bytes(4096, 11);
      final existingFile = File(p.join(destAudio.path, 'have.mp3'));
      await existingFile.writeAsBytes(t1Bytes);
      final existing = Track(
        id: 'have',
        title: 'Skyline (copy)',
        artist: 'Nova',
        album: 'Single',
        durationSeconds: 213,
        localFilePath: existingFile.path,
        format: 'mp3',
        fileSizeBytes: t1Bytes.length,
        sha256: _shaOf(t1Bytes),
        sourceProvider: 'local_file',
        addedAtMs: 1,
      );
      final service = destService(
        _FakeLibraryRepository([existing]),
        _FakePlaylistRepository(),
      );
      final preview = await service.inspect(dest);
      expect(preview.trackCount, 2);
      expect(preview.newTrackCount, 1);
      expect(preview.alreadyInLibraryCount, 1);
    });

    test('cancel during restore staging leaves library untouched', () async {
      final tracks = [
        for (var i = 0; i < 4; i++)
          await makeTrack(
            id: 't$i',
            title: 'Song $i',
            size: 2 * 1024 * 1024,
            seed: 30 + i,
          ),
      ];
      final dest = backupFile();
      await sourceService(tracks: tracks).exportToFile(dest);

      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      final token = BtmuCancelToken();
      await expectLater(
        service.restore(
          dest,
          confirm: true,
          cancelToken: token,
          onProgress: (fraction, label) => token.cancel(),
        ),
        throwsA(isA<BtmuBackupCancelled>()),
      );
      expect(library.tracks, isEmpty);
      expect(await destAudio.list().toList(), isEmpty);
      final siblings = await destAudio.parent.list().toList();
      expect(
        siblings.where((e) => p.basename(e.path).contains('staging')),
        isEmpty,
      );
    });

    test('backslash traversal and symlink entries are rejected', () async {
      String manifestJson() => jsonEncode({
            'btmusBackup': 2,
            'createdAt': '2026-12-17T00:00:00.000Z',
            'appVersion': '4.0.0',
            'counts': {'tracks': 0, 'playlists': 0},
            'totalBytes': 0,
            'tracks': <Object?>[],
            'playlists': <Object?>[],
            'settings': <String, Object?>{},
          });
      final service =
          destService(_FakeLibraryRepository(), _FakePlaylistRepository());

      // ArchiveFile rewrites backslashes to slashes, so craft the
      // backslash name by patching the stored entry name bytes:
      // 'audio/evil.mp3' -> 'audio\evil.mp3' (same length).
      final backslash = backupFile('backslash.btmu');
      var encoder = ZipFileEncoder()..create(backslash.path);
      encoder.addArchiveFile(
        ArchiveFile.string('manifest.json', manifestJson()),
      );
      encoder.addArchiveFile(
        ArchiveFile('audio/evil.mp3', 3, [1, 2, 3])..compress = false,
      );
      await encoder.close();
      final bytes = await backslash.readAsBytes();
      final nameBytes = utf8.encode('audio/evil.mp3');
      for (var i = 0; i + nameBytes.length <= bytes.length; i++) {
        var match = true;
        for (var j = 0; j < nameBytes.length; j++) {
          if (bytes[i + j] != nameBytes[j]) {
            match = false;
            break;
          }
        }
        if (match) bytes[i + 5] = 0x5C; // '/' -> '\'
      }
      await backslash.writeAsBytes(bytes);
      await expectLater(
        service.inspect(backslash),
        throwsA(isA<BackupFormatException>()),
      );

      final symlink = backupFile('symlink.btmu');
      encoder = ZipFileEncoder()..create(symlink.path);
      encoder.addArchiveFile(
        ArchiveFile.string('manifest.json', manifestJson()),
      );
      encoder.addArchiveFile(
        ArchiveFile('audio/link.mp3', 4, utf8.encode('/etc'))
          ..compress = false
          ..mode = 0xA1FF, // symlink file-type bits + 777
      );
      await encoder.close();
      await expectLater(
        service.inspect(symlink),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('symbolic link'),
          ),
        ),
      );
    });

    test('deflated audio entry restores (re-zipped backup)', () async {
      final audioBytes = _bytes(200000, 42);
      final manifest = jsonEncode({
        'btmusBackup': 2,
        'createdAt': '2026-12-17T00:00:00.000Z',
        'appVersion': '4.0.0',
        'counts': {'tracks': 1, 'playlists': 0},
        'totalBytes': audioBytes.length,
        'tracks': [
          {
            'id': 'x1',
            'title': 'Deflated',
            'artist': 'Nova',
            'album': 'Single',
            'durationSeconds': 100,
            'format': 'mp3',
            'originalFileName': 'x1.mp3',
            'fileSizeBytes': audioBytes.length,
            'sha256': _shaOf(audioBytes),
            'path': 'audio/x1.mp3',
            'artworkPath': null,
            'addedAtMs': 1700000000000,
          },
        ],
        'playlists': <Object?>[],
        'settings': <String, Object?>{},
      });
      final dest = backupFile('deflated.btmu');
      final encoder = ZipFileEncoder()..create(dest.path);
      encoder.addArchiveFile(ArchiveFile.string('manifest.json', manifest));
      // compress defaults to true: this entry is deflated.
      encoder.addArchiveFile(
        ArchiveFile('audio/x1.mp3', audioBytes.length, audioBytes),
      );
      await encoder.close();

      final library = _FakeLibraryRepository();
      final service = destService(library, _FakePlaylistRepository());
      final report = await service.restore(dest, confirm: true);
      expect(report.addedTracks, 1);
      expect(
        await _shaOfFile(File(library.tracks.single.localFilePath)),
        _shaOf(audioBytes),
      );
    });

    test('insert failure mid-commit rolls back rows and files', () async {
      final dest = await exportedTwo();
      final library = _FailingInsertLibraryRepository(failOnInsert: 2);
      final playlists = _FakePlaylistRepository();
      final service = destService(library, playlists);
      await expectLater(
        service.restore(dest, confirm: true),
        throwsA(isA<BackupError>()),
      );
      expect(library.tracks, isEmpty);
      expect(playlists.stored, isEmpty);
      expect(await destAudio.list().toList(), isEmpty);
    });
  });

  group('isArchiveBackup', () {
    test('distinguishes archive backup from old JSON backup', () async {
      final track = await makeTrack(id: 't1', title: 'Skyline', seed: 11);
      final dest = backupFile();
      await sourceService(tracks: [track]).exportToFile(dest);
      expect(await BtmuArchiveService.isArchiveBackup(dest), isTrue);

      final jsonBackup = backupFile('old.btmu');
      await jsonBackup.writeAsString(
        jsonEncode(
            {'app': 'btmu', 'version': 2, 'tracks': [], 'playlists': []}),
      );
      expect(await BtmuArchiveService.isArchiveBackup(jsonBackup), isFalse);

      expect(
        await BtmuArchiveService.isArchiveBackup(backupFile('nope.btmu')),
        isFalse,
      );

      // Inspecting a JSON backup points at the old path, plainly.
      final service =
          destService(_FakeLibraryRepository(), _FakePlaylistRepository());
      await expectLater(
        service.inspect(jsonBackup),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.message,
            'message',
            contains('Old JSON'),
          ),
        ),
      );
    });
  });
}
