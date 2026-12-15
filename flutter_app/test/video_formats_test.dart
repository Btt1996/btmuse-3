import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/features/videos/video_formats.dart';

// Btmus 3.1 video room: the pure format rules and the row model.
// The platform is a parameter everywhere, so iPhone truth and
// Android truth are both tested without a device. No player, no
// sqflite, no picker — those are device tests, not claims here.

void main() {
  group('extensions per platform', () {
    test('iPhone offers MP4, MOV, M4V and nothing else', () {
      expect(
        videoExtensionsFor(VideoPlatform.ios),
        ['mp4', 'mov', 'm4v'],
      );
    });

    test('Android adds MKV and WEBM, in that order', () {
      expect(
        videoExtensionsFor(VideoPlatform.android),
        ['mp4', 'mov', 'm4v', 'mkv', 'webm'],
      );
    });

    test('anything else gets the conservative list', () {
      expect(
        videoExtensionsFor(VideoPlatform.other),
        ['mp4', 'mov', 'm4v'],
      );
    });

    test('AVI is offered nowhere', () {
      for (final platform in VideoPlatform.values) {
        expect(videoExtensionsFor(platform), isNot(contains('avi')));
        expect(isSupportedVideoFileName('old.avi', platform), isFalse);
      }
    });
  });

  group('isSupportedVideoFileName', () {
    test('accepts the three containers on both platforms, any case', () {
      for (final platform in [VideoPlatform.ios, VideoPlatform.android]) {
        expect(isSupportedVideoFileName('drive.MP4', platform), isTrue);
        expect(isSupportedVideoFileName('coast.mov', platform), isTrue);
        expect(isSupportedVideoFileName('studio.M4v', platform), isTrue);
      }
    });

    test('iPhone refuses MKV and WEBM', () {
      expect(isSupportedVideoFileName('film.mkv', VideoPlatform.ios), isFalse);
      expect(
        isSupportedVideoFileName('clip.webm', VideoPlatform.ios),
        isFalse,
      );
    });

    test('Android accepts MKV and WEBM', () {
      expect(
        isSupportedVideoFileName('film.MKV', VideoPlatform.android),
        isTrue,
      );
      expect(
        isSupportedVideoFileName('clip.webm', VideoPlatform.android),
        isTrue,
      );
    });

    test('audio, no extension, trailing dot and dotfiles are refused', () {
      for (final name in ['song.mp3', 'video', 'video.', '.mp4', '']) {
        expect(
          isSupportedVideoFileName(name, VideoPlatform.android),
          isFalse,
          reason: name,
        );
      }
    });

    test('only the last dot counts', () {
      expect(videoExtensionOf('clip.final.MP4'), 'mp4');
      expect(videoExtensionOf('clip.mp4.txt'), 'txt');
      expect(
        isSupportedVideoFileName('clip.mp4.txt', VideoPlatform.ios),
        isFalse,
      );
    });

    test('a path is judged by its file name', () {
      expect(videoExtensionOf('/tmp/picked/A Night Drive.mov'), 'mov');
      expect(videoExtensionOf(r'C:\clips\drive.m4v'), 'm4v');
    });
  });

  group('labels and titles', () {
    test('MKV and WEBM are the device-dependent ones, any case', () {
      expect(isDeviceDependentVideoExtension('MKV'), isTrue);
      expect(isDeviceDependentVideoExtension('.webm'), isTrue);
      expect(isDeviceDependentVideoExtension('mp4'), isFalse);
      expect(isDeviceDependentVideoExtension('MOV'), isFalse);
    });

    test('title is the file name without its extension', () {
      expect(videoTitleFromFileName('A Night Drive.mp4'), 'A Night Drive');
      expect(videoTitleFromFileName('clip.final.MOV'), 'clip.final');
      expect(videoTitleFromFileName('/tmp/x/Coast Road.m4v'), 'Coast Road');
    });

    test('a nameless file still gets a title, never an empty row', () {
      expect(videoTitleFromFileName('   '), 'Untitled video');
      expect(videoTitleFromFileName('.mp4'), '.mp4');
    });

    test('the format note never promises MKV or AVI on iPhone', () {
      final note = videoFormatNote(VideoPlatform.ios);
      expect(note, contains('MP4, MOV and M4V'));
      expect(note, contains('do not play on iPhone'));
    });

    test('the Android note labels MKV and WEBM as codec-dependent', () {
      final note = videoFormatNote(VideoPlatform.android);
      expect(note, contains('MKV and WEBM'));
      expect(note, contains('depends on the codecs'));
    });
  });

  group('formatVideoDuration', () {
    test('minutes and seconds under an hour', () {
      expect(formatVideoDuration(Duration.zero), '0:00');
      expect(formatVideoDuration(const Duration(seconds: 9)), '0:09');
      expect(
        formatVideoDuration(const Duration(minutes: 12, seconds: 8)),
        '12:08',
      );
    });

    test('hours appear at an hour, padded minutes', () {
      expect(
        formatVideoDuration(
          const Duration(hours: 1, minutes: 2, seconds: 3),
        ),
        '1:02:03',
      );
    });

    test('negative clamps to zero', () {
      expect(formatVideoDuration(const Duration(seconds: -5)), '0:00');
    });
  });

  group('VideoItem map', () {
    test('round-trips every field', () {
      const video = VideoItem(
        id: 'v1',
        title: 'A Night Drive',
        localFilePath: '/docs/btmu_video/v1.mp4',
        format: 'MP4',
        fileSizeBytes: 123456789,
        sha256: 'abc123',
        durationMs: 2149000,
        addedAtMs: 999,
      );
      final restored = VideoItem.fromMap(video.toMap());
      expect(restored.id, video.id);
      expect(restored.title, video.title);
      expect(restored.localFilePath, video.localFilePath);
      expect(restored.format, video.format);
      expect(restored.fileSizeBytes, video.fileSizeBytes);
      expect(restored.sha256, video.sha256);
      expect(restored.durationMs, video.durationMs);
      expect(restored.addedAtMs, video.addedAtMs);
    });

    test('an unknown duration stays null, never a fake zero', () {
      const video = VideoItem(
        id: 'v2',
        title: 'Fresh import',
        localFilePath: '/docs/btmu_video/v2.mov',
        format: 'MOV',
        fileSizeBytes: 10,
        sha256: 'def',
        addedAtMs: 1,
      );
      expect(video.toMap()['duration_ms'], isNull);
      expect(VideoItem.fromMap(video.toMap()).durationMs, isNull);
    });

    test('copyWith records a duration and keeps the rest', () {
      const video = VideoItem(
        id: 'v3',
        title: 'Coast',
        localFilePath: '/docs/btmu_video/v3.m4v',
        format: 'M4V',
        fileSizeBytes: 10,
        sha256: 'ghi',
        addedAtMs: 2,
      );
      final opened = video.copyWith(durationMs: 60000);
      expect(opened.durationMs, 60000);
      expect(opened.id, 'v3');
      expect(opened.sha256, 'ghi');
    });
  });
}
