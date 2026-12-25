// Phase 7 hardening: cross-feature chains + scale sanity.
// provider-imported track -> scan embed -> backup -> restore;
// mod provider lifecycle; theme disable returns btbg55 exactly;
// large catalog parse; credentials never in archive bytes.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:btmu/app/sea/living_sea.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/utilities/tag_writer/tag_writer.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/backup/btmu_archive_service.dart';
import 'package:btmu/features/mods/mod_package.dart';
import 'package:btmu/features/mods/mod_runtime.dart';
import 'package:btmu/features/mods/mod_store.dart';
import 'package:btmu/features/playlist_import/m3u_parser.dart';
import 'package:flutter/material.dart' show Color;
import 'package:btmu/features/provider/provider_store.dart';
import 'package:btmu/features/scan_data/cover_sources.dart';
import 'package:btmu/features/scan_data/scan_data_service.dart';

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');

class _Lib extends LibraryRepository {
  _Lib([List<Track> initial = const []])
      : tracks = List.of(initial),
        super(LocalDatabase.instance);
  final List<Track> tracks;
  @override
  Future<List<Track>> getAllTracks(
          {String? query, bool favoritesOnly = false}) async =>
      List.of(tracks);
  @override
  Future<void> insertTrack(Track t) async => tracks.add(t);
  @override
  Future<void> deleteTrack(Track t) async =>
      tracks.removeWhere((x) => x.id == t.id);
  @override
  Future<void> updateTrackAfterArtworkEmbed({
    required String trackId,
    required String sha256,
    required int fileSizeBytes,
    required String artworkPath,
    String? title,
    String? artist,
    String? album,
  }) async {
    final i = tracks.indexWhere((t) => t.id == trackId);
    if (i >= 0) {
      tracks[i] = tracks[i].copyWith(
          sha256: sha256, fileSizeBytes: fileSizeBytes, artworkPath: artworkPath);
    }
  }
}

class _Playlists extends PlaylistRepository {
  _Playlists([List<Playlist> initial = const []])
      : stored = List.of(initial),
        super(LocalDatabase.instance);
  final List<Playlist> stored;
  var _n = 1;
  @override
  Future<List<Playlist>> getAllPlaylists() async => List.of(stored);
  @override
  Future<Playlist> createPlaylist(
      {required String name, String description = ''}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final pl = Playlist(
        id: 'pl-${_n++}',
        name: name,
        description: description,
        createdAtMs: now,
        updatedAtMs: now);
    stored.add(pl);
    return pl;
  }

  @override
  Future<void> addTrackToPlaylist(String playlistId, String trackId) async {
    final i = stored.indexWhere((pl) => pl.id == playlistId);
    if (i >= 0 && !stored[i].trackIds.contains(trackId)) {
      stored[i] =
          stored[i].copyWith(trackIds: [...stored[i].trackIds, trackId]);
    }
  }

  @override
  Future<void> deletePlaylist(String playlistId) async =>
      stored.removeWhere((pl) => pl.id == playlistId);
}

class _Search extends CoverSearchService {
  @override
  Future<CoverSearchResult> searchDetailed(CoverQuery q) async =>
      CoverSearchResult([
        CoverCandidate(
            title: q.title,
            artist: q.artist,
            album: q.album,
            durationSeconds: q.durationSeconds,
            coverUrl: 'https://example.com/c.png',
            source: 'test',
            score: 95)
      ]);
  @override
  Future<({Uint8List bytes, String mimeType})> downloadCover(
          CoverCandidate c) async =>
      (bytes: Uint8List.fromList(_png), mimeType: 'image/png');
}

void main() {
  late Directory tmp;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('phase7_');
    seaDominantOverrides.clear();
  });
  tearDown(() async {
    seaDominantOverrides.clear();
    await tmp.delete(recursive: true);
  });

  test('chain: provider track -> scan embed -> backup -> restore, '
      'no credentials in archive', () async {
    final audioDir = Directory(p.join(tmp.path, 'audio'))..createSync();
    final artDir = Directory(p.join(tmp.path, 'art'))..createSync();
    final file = File(p.join(audioDir.path, 'midnight.mp3'));
    await file.writeAsBytes([...List.filled(400, 0xFF), 0xFB, 9, 8, 7]);
    final track = Track(
      id: 't-provider-1',
      title: 'Midnight Sea',
      artist: 'Charbon',
      album: 'Sea Album',
      durationSeconds: 238,
      localFilePath: file.path,
      format: 'mp3',
      fileSizeBytes: await file.length(),
      sha256: sha256.convert(await file.readAsBytes()).toString(),
      sourceProvider: 'provider:sea-search',
      addedAtMs: 1,
    );
    final lib = _Lib([track]);
    final playlists = _Playlists([
      Playlist(
          id: 'pl1',
          name: 'Sea',
          description: '',
          createdAtMs: 1,
          updatedAtMs: 1,
          trackIds: [track.id])
    ]);

    // Scan embeds cover inside the provider-downloaded file.
    final scan = ScanDataService(
        library: lib, search: _Search(), artworkDir: () async => artDir);
    final result = await scan.scan(track);
    expect(result.outcome, ScanOutcome.embedded);
    expect(TagWriter.extractCover(await file.readAsBytes(), 'mp3'), _png);

    // Backup with secret-looking settings seeded; none may leak.
    const secret = 'SUPER-SECRET-VALUE-12345';
    final backup = BtmuArchiveService(
      library: lib,
      playlists: playlists,
      audioDirectory: audioDir,
      artworkDirectory: artDir,
      settingsProvider: () => {
        'theme': 'btbg55',
        'providerCredential': secret,
        'authHeader': secret,
        'bearer': secret,
        'sessionCookie': secret,
        'telegramToken': secret,
        'nested': {'privateKey': secret},
      },
    );
    final archiveFile = File(p.join(tmp.path, 'backup.btmu'));
    await backup.exportToFile(archiveFile);
    final archiveBytes = await archiveFile.readAsBytes();
    expect(latin1.decode(archiveBytes, allowInvalid: true).contains(secret),
        isFalse,
        reason: 'credential leaked into .btmu archive');

    // Restore into a fresh library.
    final destAudio = Directory(p.join(tmp.path, 'dest-audio'))..createSync();
    final destArt = Directory(p.join(tmp.path, 'dest-art'))..createSync();
    final freshLib = _Lib();
    final freshPlaylists = _Playlists();
    final restore = BtmuArchiveService(
      library: freshLib,
      playlists: freshPlaylists,
      audioDirectory: destAudio,
      artworkDirectory: destArt,
    );
    final preview = await restore.inspect(archiveFile);
    expect(preview.newTrackCount, 1);
    await restore.restore(archiveFile, confirm: true);
    expect(freshLib.tracks, hasLength(1));
    final restored = freshLib.tracks.single;
    expect(restored.sourceProvider, 'provider:sea-search');
    expect(restored.sha256, lib.tracks.single.sha256);
    final restoredBytes = await File(restored.localFilePath).readAsBytes();
    expect(restoredBytes, await file.readAsBytes());
    expect(TagWriter.extractCover(restoredBytes, 'mp3'), _png,
        reason: 'embedded cover must survive backup/restore');
    expect(freshPlaylists.stored.single.trackIds, [restored.id]);
  });

  test('mod provider pruned on disable/safe-mode, user-disabled stays',
      () async {
    Map<String, Object?> manifest() => {
          'btmusMod': 1,
          'id': 'com.example.prov',
          'name': 'Prov Mod',
          'author': 'Example',
          'version': '1.0.0',
          'description': 'Adds provider.',
          'layer': 'A',
          'btmus': {'min': '4.0.0', 'max': null},
          'permissions': ['providers.add', 'network', 'downloads'],
          'hosts': ['archive.example.com'],
          'modules': [
            {'type': 'provider', 'file': 'provider.json'}
          ],
          'scripts': [],
        };
    final files = {
      'manifest.json': jsonEncode(manifest()),
      'provider.json': jsonEncode({
        'baseUrl': 'https://archive.example.com',
        'provider': {
          'btmusProvider': 1,
          'id': 'archive',
          'name': 'Archive',
          'mode': 'search',
          'search': {'path': '/search?q={query}&page={page}'},
          'hosts': ['archive.example.com'],
        },
      }),
    };
    final archive = Archive();
    for (final e in files.entries) {
      final bytes = utf8.encode(e.value);
      archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
    }
    final store = ModStore(Directory(p.join(tmp.path, 'mods')));
    await store.install(ModPackage.validateZip(
        ZipEncoder().encode(archive)!,
        source: 'p.zip'));
    final providers = InMemoryProviderStore();
    final runtime = ModRuntime(store, providerStore: providers);
    var state = await store.load();
    await runtime.applyAll(mods: state.mods, safeMode: false);
    expect((await providers.list()), hasLength(1));
    final rowId = (await providers.list()).single.id;

    // User disables the provider row; re-apply must not resurrect it.
    await providers.setEnabled(rowId, false);
    await runtime.applyAll(mods: state.mods, safeMode: false);
    expect((await providers.list()).single.enabled, isFalse);

    // Disabling the mod prunes its provider entirely.
    await store.setEnabled('com.example.prov', false);
    state = await store.load();
    await runtime.applyAll(mods: state.mods, safeMode: false);
    expect(await providers.list(), isEmpty);

    // Safe mode also prunes.
    await store.setEnabled('com.example.prov', true);
    state = await store.load();
    await runtime.applyAll(mods: state.mods, safeMode: false);
    expect((await providers.list()), hasLength(1));
    await runtime.applyAll(mods: state.mods, safeMode: true);
    expect(await providers.list(), isEmpty);
  });

  test('theme override then disable returns btbg55 exactly', () async {
    seaDominantOverrides[SeaPage.home] = const SeaDominant(
        dominant: Color(0xFF123456), accent: Color(0xFF654321));
    expect(SeaPage.home.sea.dominant, const Color(0xFF123456));
    seaDominantOverrides.clear();
    for (final page in SeaPage.values) {
      expect(page.sea.dominant, seaDominants[page]!.dominant);
      expect(page.sea.accent, seaDominants[page]!.accent);
    }
    expect(SeaRecipe.dominantWeight, 0.52);
    expect(SeaRecipe.fixedWeight, 0.25);
    expect(SeaRecipe.accentWeight, 0.18);
    expect(SeaRecipe.redWeight, 0.05);
  });

  test('large catalog playlist parses bounded and fast enough', () {
    final b = StringBuffer('#EXTM3U\n');
    for (var i = 0; i < 5000; i++) {
      b.writeln(
          '#EXTINF:-1 tvg-logo="https://example.com/$i.png" group-title="G${i % 20}",Channel $i');
      b.writeln('https://example.com/stream/$i.m3u8');
    }
    final sw = Stopwatch()..start();
    final parsed = M3uParser.parse(b.toString(),
        baseUrl: Uri.parse('https://example.com/list.m3u'));
    sw.stop();
    expect(parsed.entries, hasLength(5000));
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });

  test('1000-track library model operations stay sane', () {
    final tracks = List.generate(
        1000,
        (i) => Track(
              id: 't$i',
              title: 'Song $i',
              artist: 'Artist ${i % 50}',
              album: 'Album',
              durationSeconds: 200,
              localFilePath: '/tmp/$i.mp3',
              format: 'mp3',
              fileSizeBytes: 1000,
              sha256: 'h$i',
              sourceProvider: 'local',
              addedAtMs: i,
            ));
    final sw = Stopwatch()..start();
    final filtered =
        tracks.where((t) => t.title.contains('99')).toList();
    final sorted = [...tracks]
      ..sort((a, b) => b.addedAtMs.compareTo(a.addedAtMs));
    sw.stop();
    expect(filtered, isNotEmpty);
    expect(sorted.first.id, 't999');
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });
}
