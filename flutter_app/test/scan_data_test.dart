import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/core/utilities/tag_writer/tag_writer.dart';
import 'package:btmu/data/models/track.dart';
import 'package:btmu/data/repositories/library_repository.dart';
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
  @override
  Future<void> updateTrackAfterArtworkEmbed({
    required String trackId,
    required String sha256,
    required int fileSizeBytes,
    required String artworkPath,
  }) async {
    updated = {
      'id': trackId,
      'sha256': sha256,
      'size': fileSizeBytes,
      'artwork': artworkPath,
    };
  }
}

class FakeSearch extends CoverSearchService {
  FakeSearch(this.candidates);
  final List<CoverCandidate> candidates;
  @override
  Future<CoverSearchResult> searchDetailed(CoverQuery q) async => CoverSearchResult(candidates);
  @override
  Future<({Uint8List bytes, String mimeType})> downloadCover(
          CoverCandidate c) async =>
      (bytes: Uint8List.fromList(png), mimeType: 'image/png');
}

CoverCandidate cand(int score) => CoverCandidate(
      title: 'Song',
      artist: 'Artist',
      album: 'Album',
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
    final extracted =
        TagWriter.extractCover(await f.readAsBytes(), 'mp3');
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
}
