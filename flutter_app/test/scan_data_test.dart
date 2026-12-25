import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/utilities/tag_writer/tag_writer.dart';
import 'package:btmu/data/models/track.dart';
import 'package:archive/archive_io.dart';
import 'package:btmu/data/models/playlist.dart';
import 'package:btmu/data/repositories/library_repository.dart';
import 'package:btmu/data/repositories/playlist_repository.dart';
import 'package:btmu/features/backup/btmu_archive_service.dart';
import 'package:btmu/features/scan_data/cover_sources.dart';
import 'package:btmu/features/scan_data/scan_data_service.dart';
import 'package:btmu/features/scan_data/scan_data_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// 1x1 PNG
final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=');

class FakeRepo extends LibraryRepository {
  FakeRepo() : super(LocalDatabase.instance);
  Map<String, Object?>? updated;
  Map<String, Object?>? saved;
  Track? savedTrack;

  @override
  Future<List<Track>> getAllTracks(
          {String? query, bool favoritesOnly = false}) async =>
      savedTrack == null ? const [] : [savedTrack!];

  @override
  Future<void> updateTrackAfterMetadataSave({
    required String trackId,
    required String title,
    required String artist,
    required String album,
    required String? genre,
    required String sha256,
    required int fileSizeBytes,
    String? artworkPath,
  }) async {
    saved = {
      'id': trackId,
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      'sha256': sha256,
      'size': fileSizeBytes,
      'artwork': artworkPath,
    };
  }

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
    updated = {
      'id': trackId,
      'sha256': sha256,
      'size': fileSizeBytes,
      'artwork': artworkPath,
      'title': title,
      'artist': artist,
      'album': album,
    };
  }
}

class FakeSearch extends CoverSearchService {
  FakeSearch(this.candidates);
  final List<CoverCandidate> candidates;
  @override
  Future<CoverSearchResult> searchDetailed(CoverQuery q) async =>
      CoverSearchResult(candidates);
  @override
  Future<({Uint8List bytes, String mimeType})> downloadCover(
          CoverCandidate c) async =>
      (bytes: Uint8List.fromList(png), mimeType: 'image/png');
}

class FakePlaylists extends PlaylistRepository {
  FakePlaylists() : super(LocalDatabase.instance);
  @override
  Future<List<Playlist>> getAllPlaylists() async => const [];
}

CoverCandidate cand(int score) => CoverCandidate(
      title: 'Real Title',
      artist: 'Real Artist',
      album: 'Real Album',
      genre: 'Rock',
      durationSeconds: 200,
      coverUrl: 'https://example.com/c$score.png',
      source: 'test',
      score: score,
    );

Track track(String path, String format) => Track(
      id: 't1',
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
      durationSeconds: 200,
      localFilePath: path,
      format: format,
      fileSizeBytes: 10,
      sha256: 'old',
      sourceProvider: 'local',
      addedAtMs: 1,
    );

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp());
  tearDown(() async => tmp.delete(recursive: true));

  Future<File> mp3() async {
    final f = File('${tmp.path}/song.mp3');
    await f.writeAsBytes([...List.filled(200, 0xFF), 0xFB, 1, 2, 3]);
    return f;
  }

  test('confident match embeds into file and updates DB record', () async {
    final f = await mp3();
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch([cand(95)]),
        artworkDir: () async => tmp);
    final r = await svc.scan(track(f.path, 'mp3'));
    expect(r.outcome, ScanOutcome.embedded);
    final extracted = TagWriter.extractCover(await f.readAsBytes(), 'mp3');
    expect(extracted, png);
    expect(repo.updated?['sha256'], isNot('old'));
    expect(File(repo.updated!['artwork'] as String).existsSync(), isTrue);
  });

  test('uncertain match asks user, embeds nothing', () async {
    final f = await mp3();
    final before = await f.readAsBytes();
    final svc = ScanDataService(
        library: FakeRepo(),
        search: FakeSearch([cand(70)]),
        artworkDir: () async => tmp);
    final r = await svc.scan(track(f.path, 'mp3'));
    expect(r.outcome, ScanOutcome.needsChoice);
    expect(await f.readAsBytes(), before);
  });

  test('weak match not found, file untouched', () async {
    final f = await mp3();
    final before = await f.readAsBytes();
    final svc = ScanDataService(
        library: FakeRepo(),
        search: FakeSearch([cand(20)]),
        artworkDir: () async => tmp);
    final r = await svc.scan(track(f.path, 'mp3'));
    expect(r.outcome, ScanOutcome.notFound);
    expect(await f.readAsBytes(), before);
  });

  testWidgets('candidate sheet golden', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final svc = ScanDataService(
        library: FakeRepo(),
        search: FakeSearch([cand(70), cand(65)]),
        artworkDir: () async => tmp);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          backgroundColor: const Color(0xFF0A0A09),
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ScanDataSheet(
                track: track('${tmp.path}/s.mp3', 'mp3'), service: svc),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Scan data of song'), findsOneWidget);
    expect(find.text('Choose the right cover.'), findsOneWidget);
    await expectLater(find.byType(ScanDataSheet),
        matchesGoldenFile('goldens/scan_data_choose.png'));
  });

  test('confident scan embeds cover only; scanned data saved on demand',
      () async {
    final f = await mp3();
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch([cand(95)]),
        artworkDir: () async => tmp);
    final r = await svc.scan(track(f.path, 'mp3'));
    expect(r.outcome, ScanOutcome.embedded);
    expect(r.candidate?.title, 'Real Title');
    // Title/artist/album/genre NOT auto-overwritten in file or DB.
    expect(
        TagWriter.extractMetadata(await f.readAsBytes(), 'mp3').title, isNull);
    expect(repo.saved, isNull);

    final saved = await svc.saveMetadata(
      r.track!,
      title: r.candidate!.title,
      artist: r.candidate!.artist,
      album: r.candidate!.album,
      genre: r.candidate!.genre,
      candidate: r.candidate,
      downloadCandidateCover: false,
    );
    expect(saved.outcome, ScanOutcome.metadataSaved);
    final tags = TagWriter.extractMetadata(await f.readAsBytes(), 'mp3');
    expect(tags.title, 'Real Title');
    expect(tags.artist, 'Real Artist');
    expect(tags.album, 'Real Album');
    expect(tags.genre, 'Rock');
    expect(TagWriter.extractCover(await f.readAsBytes(), 'mp3'), png);
    expect(repo.saved?['title'], 'Real Title');
    expect(repo.saved?['genre'], 'Rock');
    expect(saved.track?.title, 'Real Title');
  });

  test('candidate save downloads cover and writes data + DB', () async {
    final f = await mp3();
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch([cand(70)]),
        artworkDir: () async => tmp);
    final c = cand(70);
    final r = await svc.saveMetadata(track(f.path, 'mp3'),
        title: c.title,
        artist: c.artist,
        album: c.album,
        genre: c.genre,
        candidate: c);
    expect(r.outcome, ScanOutcome.metadataSaved);
    expect(TagWriter.extractCover(await f.readAsBytes(), 'mp3'), png);
    expect(
        TagWriter.extractMetadata(await f.readAsBytes(), 'mp3').genre, 'Rock');
    expect(File(repo.saved!['artwork'] as String).existsSync(), isTrue);
    expect(repo.saved?['sha256'], isNot('old'));
  });

  test('manual save writes file tags + DB, lands in .btmu backup', () async {
    final f = await mp3();
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch(const []),
        artworkDir: () async => tmp);
    final r = await svc.saveMetadata(track(f.path, 'mp3'),
        title: 'Manual Title',
        artist: 'Manual Artist',
        album: 'Manual Album',
        genre: 'Jazz');
    expect(r.outcome, ScanOutcome.metadataSaved);
    expect(
        TagWriter.extractMetadata(await f.readAsBytes(), 'mp3'),
        const SongTags(
            title: 'Manual Title',
            artist: 'Manual Artist',
            album: 'Manual Album',
            genre: 'Jazz'));
    expect(repo.saved?['genre'], 'Jazz');

    // .btmu backup (songs + track metadata) contains the manual data
    // in the manifest AND in the backed-up song file tags.
    repo.savedTrack = r.track;
    final backup = File('${tmp.path}/backup.btmu');
    await BtmuArchiveService(
            library: repo, playlists: FakePlaylists(), audioDirectory: tmp)
        .exportToFile(backup);
    final archive = ZipDecoder().decodeBuffer(InputFileStream(backup.path));
    final manifest = jsonDecode(utf8.decode(archive.files
        .firstWhere((e) => e.name == 'manifest.json')
        .content as List<int>)) as Map<String, dynamic>;
    final entry = (manifest['tracks'] as List).single as Map;
    expect(entry['title'], 'Manual Title');
    expect(entry['artist'], 'Manual Artist');
    expect(entry['album'], 'Manual Album');
    expect(entry['genre'], 'Jazz');
    final audioEntry =
        archive.files.firstWhere((e) => e.name.startsWith('audio/'));
    final audioTags = TagWriter.extractMetadata(
        Uint8List.fromList(audioEntry.content as List<int>), 'mp3');
    expect(audioTags.title, 'Manual Title');
    expect(audioTags.genre, 'Jazz');
  });

  test('manual save on WAV is DB-only, file unchanged', () async {
    final f = File('${tmp.path}/song.wav');
    final original = [...ascii.encode('RIFF'), ...List.filled(200, 7)];
    await f.writeAsBytes(original);
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch(const []),
        artworkDir: () async => tmp);
    final r = await svc.saveMetadata(track(f.path, 'wav'),
        title: 'Wav Title', artist: 'A', album: 'B', genre: 'Folk');
    expect(r.outcome, ScanOutcome.metadataDbOnly);
    expect(r.message, contains('.btmu backup'));
    expect(await f.readAsBytes(), original);
    expect(repo.saved?['title'], 'Wav Title');
    expect(repo.saved?['genre'], 'Folk');
    expect(r.track?.genre, 'Folk');
  });

  testWidgets('candidate choice shows Save new data to song', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = File('${tmp.path}/s.mp3');
    await tester.runAsync(() => f.writeAsBytes(List.filled(300, 0xFF)));
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch([cand(70), cand(65)]),
        artworkDir: () async => tmp);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ScanDataSheet(track: track(f.path, 'mp3'), service: svc),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Save new data to song'), findsNothing);
    await tester.tap(find.text('Real Title · Real Artist').first);
    await tester.pump();
    expect(find.text('Save new data to song'), findsOneWidget);
    expect(find.text('Save cover only'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save new data to song'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.textContaining('Saved into the song file'), findsOneWidget);
    expect(repo.saved?['title'], 'Real Title');
  });

  testWidgets('not found shows manual form and saves manually', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final f = File('${tmp.path}/s.mp3');
    await tester.runAsync(() => f.writeAsBytes(List.filled(300, 0xFF)));
    final repo = FakeRepo();
    final svc = ScanDataService(
        library: repo,
        search: FakeSearch(const []),
        artworkDir: () async => tmp);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ScanDataSheet(track: track(f.path, 'mp3'), service: svc),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Save manually'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Typed Title');
    await tester.enterText(find.byType(TextField).at(1), 'Typed Artist');
    await tester.enterText(find.byType(TextField).at(3), 'Blues');
    await tester.ensureVisible(find.text('Save manually'));
    await tester.runAsync(() async {
      await tester.tap(find.text('Save manually'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(find.textContaining('Saved into the song file'), findsOneWidget);
    expect(repo.saved?['title'], 'Typed Title');
    expect(repo.saved?['genre'], 'Blues');
  });
}
