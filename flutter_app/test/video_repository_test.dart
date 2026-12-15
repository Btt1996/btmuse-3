import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:btmu/core/errors/app_failure.dart';
import 'package:btmu/core/storage/local_database.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/data/repositories/video_repository.dart';
import 'package:btmu/features/videos/video_formats.dart';

// Btmus 3.1 video room, repository rules against a temp folder and
// an in-memory row store. NOTE on scope, same as the queue tests:
// this repo has no sqflite test double and the suite deliberately
// never opens a sqflite database, so the v5 -> v6 migration itself
// and the sqflite store are a CI/device follow-up. What is proven
// here is every rule the repository owns: format gate, hashing,
// dedup (including the stale-row and raced-insert paths), copying,
// duration write-back, and delete-row-and-file.

class _MemoryVideoRowStore implements VideoRowStore {
  final List<VideoItem> rows = [];

  @override
  Future<List<VideoItem>> getAll() async {
    return List.of(rows)..sort((a, b) => b.addedAtMs.compareTo(a.addedAtMs));
  }

  @override
  Future<List<VideoItem>> findBySha256(String sha256) async {
    return rows.where((v) => v.sha256 == sha256).toList()
      ..sort((a, b) => a.addedAtMs.compareTo(b.addedAtMs));
  }

  @override
  Future<VideoItem?> insertIfAbsent(VideoItem video) async {
    for (final row in rows) {
      if (row.sha256 == video.sha256) return row;
    }
    rows.add(video);
    return null;
  }

  @override
  Future<void> updateDurationMs(String id, int durationMs) async {
    final i = rows.indexWhere((v) => v.id == id);
    if (i >= 0) rows[i] = rows[i].copyWith(durationMs: durationMs);
  }

  @override
  Future<void> deleteById(String id) async {
    rows.removeWhere((v) => v.id == id);
  }
}

/// A store whose pre-check sees nothing, so the insert-time re-check
/// is the only thing standing between a race and a duplicate row.
class _RacingVideoRowStore extends _MemoryVideoRowStore {
  @override
  Future<List<VideoItem>> findBySha256(String sha256) async => [];
}

void main() {
  late Directory temp;
  late Directory sourceDir;
  late Directory videoDir;
  late _MemoryVideoRowStore store;
  late VideoRepository repo;
  var idCounter = 0;
  var clock = 0;

  VideoRepository buildRepo(VideoRowStore rowStore) {
    return VideoRepository.withStore(
      store: rowStore,
      videoDirectory: () async => videoDir,
      newId: () => 'video-${++idCounter}',
      nowMs: () => ++clock * 1000,
    );
  }

  Future<File> writeSource(String name, List<int> bytes) async {
    final file = File(p.join(sourceDir.path, name));
    await file.writeAsBytes(bytes);
    return file;
  }

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('btmus_video_test_');
    sourceDir = await Directory(p.join(temp.path, 'picked')).create();
    videoDir = Directory(p.join(temp.path, 'btmu_video'));
    store = _MemoryVideoRowStore();
    idCounter = 0;
    clock = 0;
    repo = buildRepo(store);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('schema is v6 (videos table added, everything else kept)', () {
    expect(LocalDatabase.schemaVersion, 6);
  });

  group('import', () {
    test(
        'copies into btmu_video, titles from the file name, '
        'leaves the original alone', () async {
      final bytes = List<int>.generate(5000, (i) => i % 251);
      final source = await writeSource('picker-cache-1', bytes);
      final progress = <double>[];

      final result = await repo.importFile(
        sourceFile: source,
        originalFileName: 'A Night Drive.MP4',
        platform: VideoPlatform.ios,
        onCopyProgress: progress.add,
      );

      expect(result, isA<VideoImported>());
      final video = (result as VideoImported).video;
      expect(video.title, 'A Night Drive');
      expect(video.format, 'MP4');
      expect(video.fileSizeBytes, bytes.length);
      expect(video.sha256, isNotEmpty);
      expect(video.durationMs, isNull);
      expect(video.localFilePath, p.join(videoDir.path, 'video-1.mp4'));
      expect(await File(video.localFilePath).readAsBytes(), bytes);
      expect(await source.exists(), isTrue);
      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
      expect(store.rows, hasLength(1));
    });

    test(
        'the same bytes under another name are a duplicate, '
        'nothing copied twice', () async {
      final bytes = List<int>.generate(2000, (i) => i % 97);
      final first = await writeSource('a', bytes);
      final second = await writeSource('b', bytes);

      await repo.importFile(
        sourceFile: first,
        originalFileName: 'Coast Road.mov',
        platform: VideoPlatform.ios,
      );
      final result = await repo.importFile(
        sourceFile: second,
        originalFileName: 'Coast Road copy.mov',
        platform: VideoPlatform.ios,
      );

      expect(result, isA<VideoDuplicate>());
      expect(
        (result as VideoDuplicate).existingVideo.title,
        'Coast Road',
      );
      expect(store.rows, hasLength(1));
      expect(await videoDir.list().length, 1);
    });

    test('a stale row whose file is gone does not block re-import', () async {
      final bytes = List<int>.generate(1500, (i) => i % 61);
      final source = await writeSource('a', bytes);
      final first = await repo.importFile(
        sourceFile: source,
        originalFileName: 'Studio Session.m4v',
        platform: VideoPlatform.ios,
      ) as VideoImported;
      await File(first.video.localFilePath).delete();

      final again = await repo.importFile(
        sourceFile: source,
        originalFileName: 'Studio Session.m4v',
        platform: VideoPlatform.ios,
      );

      expect(again, isA<VideoImported>());
      expect(store.rows, hasLength(1));
      expect(store.rows.single.id, isNot(first.video.id));
      expect(await File(store.rows.single.localFilePath).exists(), isTrue);
    });

    test('a raced insert loses, and its copy is removed again', () async {
      final racing = _RacingVideoRowStore();
      final racingRepo = buildRepo(racing);
      final bytes = List<int>.generate(1200, (i) => i % 43);
      final source = await writeSource('a', bytes);

      await racingRepo.importFile(
        sourceFile: source,
        originalFileName: 'Family Archive.mp4',
        platform: VideoPlatform.android,
      );
      final result = await racingRepo.importFile(
        sourceFile: source,
        originalFileName: 'Family Archive.mp4',
        platform: VideoPlatform.android,
      );

      expect(result, isA<VideoDuplicate>());
      expect(racing.rows, hasLength(1));
      expect(await videoDir.list().length, 1);
    });

    test('iPhone refuses MKV and AVI before copying anything', () async {
      final source = await writeSource('a', [1, 2, 3]);
      for (final name in ['film.mkv', 'old.avi', 'song.mp3']) {
        await expectLater(
          repo.importFile(
            sourceFile: source,
            originalFileName: name,
            platform: VideoPlatform.ios,
          ),
          throwsA(isA<ValidationFailure>()),
          reason: name,
        );
      }
      expect(store.rows, isEmpty);
      expect(await videoDir.exists(), isFalse);
    });

    test('Android accepts MKV and WEBM', () async {
      final mkv = await writeSource('a', [1, 2, 3, 4]);
      final webm = await writeSource('b', [5, 6, 7, 8]);
      final one = await repo.importFile(
        sourceFile: mkv,
        originalFileName: 'film.mkv',
        platform: VideoPlatform.android,
      );
      final two = await repo.importFile(
        sourceFile: webm,
        originalFileName: 'clip.webm',
        platform: VideoPlatform.android,
      );
      expect(one, isA<VideoImported>());
      expect(two, isA<VideoImported>());
      expect(store.rows.map((v) => v.format), containsAll(['MKV', 'WEBM']));
    });

    test('empty and missing files are refused', () async {
      final empty = await writeSource('empty', []);
      await expectLater(
        repo.importFile(
          sourceFile: empty,
          originalFileName: 'empty.mp4',
          platform: VideoPlatform.ios,
        ),
        throwsA(isA<ValidationFailure>()),
      );
      await expectLater(
        repo.importFile(
          sourceFile: File(p.join(sourceDir.path, 'gone')),
          originalFileName: 'gone.mp4',
          platform: VideoPlatform.ios,
        ),
        throwsA(isA<ValidationFailure>()),
      );
      expect(store.rows, isEmpty);
    });

    test('different bytes are different videos, newest first', () async {
      await repo.importFile(
        sourceFile: await writeSource('a', [1, 1, 1]),
        originalFileName: 'First.mp4',
        platform: VideoPlatform.ios,
      );
      await repo.importFile(
        sourceFile: await writeSource('b', [2, 2, 2]),
        originalFileName: 'Second.mp4',
        platform: VideoPlatform.ios,
      );
      final all = await repo.getAllVideos();
      expect(all.map((v) => v.title), ['Second', 'First']);
    });
  });

  group('duration and delete', () {
    Future<VideoItem> importOne() async {
      final result = await repo.importFile(
        sourceFile: await writeSource('a', [9, 9, 9, 9]),
        originalFileName: 'Drive.mp4',
        platform: VideoPlatform.ios,
      );
      return (result as VideoImported).video;
    }

    test('first open records the duration; zero and repeats do not', () async {
      final video = await importOne();
      expect(await repo.recordDuration(video, Duration.zero), isFalse);
      expect(
        await repo.recordDuration(
          video,
          const Duration(minutes: 35, seconds: 49),
        ),
        isTrue,
      );
      final stored = (await repo.getAllVideos()).single;
      expect(stored.durationMs,
          const Duration(minutes: 35, seconds: 49).inMilliseconds);
      expect(
        await repo.recordDuration(
          stored,
          const Duration(minutes: 35, seconds: 49),
        ),
        isFalse,
      );
    });

    test('delete removes the row and the copy, never the original', () async {
      final video = await importOne();
      await repo.deleteVideo(video);
      expect(store.rows, isEmpty);
      expect(await File(video.localFilePath).exists(), isFalse);
      expect(await File(p.join(sourceDir.path, 'a')).exists(), isTrue);
    });

    test(
        'deleting a video whose copy is already gone still clears '
        'the row', () async {
      final video = await importOne();
      await File(video.localFilePath).delete();
      await repo.deleteVideo(video);
      expect(store.rows, isEmpty);
    });
  });
}
