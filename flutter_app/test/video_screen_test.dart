import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/data/models/video_item.dart';
import 'package:btmu/features/videos/video_providers.dart';
import 'package:btmu/features/videos/videos_screen.dart';

// Btmus 3.1 video room, screen rendering only: empty state, featured
// video plus rows, honest footer, delete confirmation. The provider
// is overridden with fixed rows — no sqflite, no picker, no player
// plugin. Real playback, import and the audio session are device
// tests; this file does not pretend to prove them.

ThemeData _theme(BttThemeVariant variant) {
  final base = ThemeData.dark().textTheme;
  return BttTheme.buildDarkThemeFromTextThemes(
    variant: variant,
    bodyTextTheme: base,
    displayStyle: const TextStyle(fontWeight: FontWeight.w700),
    monoTextTheme: base,
  );
}

Widget _app(List<VideoItem> videos, {BttThemeVariant? variant}) {
  final v = variant ?? BttThemeVariant.signature;
  BttColors.applyVariant(v);
  return ProviderScope(
    overrides: [videosProvider.overrideWith((ref) async => videos)],
    child: MaterialApp(theme: _theme(v), home: const VideosScreen()),
  );
}

const _videos = [
  VideoItem(
    id: 'v1',
    title: 'A Night Drive',
    localFilePath: '/docs/btmu_video/v1.mp4',
    format: 'MP4',
    fileSizeBytes: 251658240,
    sha256: 'a',
    durationMs: 2149000,
    addedAtMs: 3000,
  ),
  VideoItem(
    id: 'v2',
    title: 'The Coast Road',
    localFilePath: '/docs/btmu_video/v2.mov',
    format: 'MOV',
    fileSizeBytes: 104857600,
    sha256: 'b',
    addedAtMs: 2000,
  ),
  VideoItem(
    id: 'v3',
    title: 'Studio Session',
    localFilePath: '/docs/btmu_video/v3.mkv',
    format: 'MKV',
    fileSizeBytes: 52428800,
    sha256: 'c',
    durationMs: 2530000,
    addedAtMs: 1000,
  ),
];

void main() {
  tearDown(() => BttColors.applyVariant(BttThemeVariant.signature));

  void phone(WidgetTester tester, {double height = 844}) {
    tester.view.physicalSize = Size(390, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('empty room: header, import, no fake content', (tester) async {
    phone(tester, height: 1200);
    await tester.pumpWidget(_app(const []));
    await tester.pumpAndSettle();

    expect(find.text('Videos'), findsOneWidget);
    expect(find.text('No videos yet'), findsOneWidget);
    expect(find.text('Import video'), findsOneWidget);
    expect(
      find.textContaining('not included in Btmus backup'),
      findsOneWidget,
    );
    expect(find.textContaining('never enter the music queue'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('featured video, hairline rows, honest meta', (tester) async {
    phone(tester, height: 1500);
    await tester.pumpWidget(_app(_videos));
    await tester.pumpAndSettle();

    expect(find.text('A Night Drive'), findsOneWidget);
    expect(find.text('ON THIS PHONE'), findsOneWidget);
    expect(find.text('The Coast Road'), findsOneWidget);
    expect(find.text('Studio Session'), findsOneWidget);
    // Known duration shown, unknown duration simply absent, the
    // Android-only container labelled device-dependent.
    expect(find.textContaining('35:49'), findsOneWidget);
    expect(find.textContaining('MOV'), findsWidgets);
    expect(find.textContaining('device-dependent'), findsOneWidget);
    expect(find.textContaining('0:00'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('delete asks first and says the original is untouched',
      (tester) async {
    phone(tester, height: 1500);
    await tester.pumpWidget(_app(_videos));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete video'));
    await tester.pumpAndSettle();

    expect(find.text('Delete this video?'), findsOneWidget);
    expect(
      find.textContaining('original file you picked is not touched'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('A Night Drive'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mono tokens render the same room without overflow',
      (tester) async {
    phone(tester);
    await tester.pumpWidget(_app(_videos, variant: BttThemeVariant.mono));
    await tester.pumpAndSettle();
    expect(find.text('Videos'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
