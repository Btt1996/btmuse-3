import 'package:btmu/app/sea/living_sea.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SeaFallbackPainter fallbackPainterOf(WidgetTester tester) {
  final CustomPaint paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(LivingSea),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as SeaFallbackPainter;
}

/// Pump in frame-sized steps: the sea clamps per-frame dt (anti-jump
/// on resume), so one big pump cannot complete a 650ms morph.
Future<void> pumpSteps(WidgetTester tester, int milliseconds) async {
  int remaining = milliseconds;
  while (remaining > 0) {
    final int step = remaining >= 50 ? 50 : remaining;
    await tester.pump(Duration(milliseconds: step));
    remaining -= step;
  }
}

Widget seaApp(SeaPage page, {bool reduceMotion = false}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: LivingSea(page: page, forceFallback: true),
    ),
  );
}

void main() {
  group('sea dominants (85/15, architecture §2.2)', () {
    test('every page has a dominant', () {
      for (final SeaPage page in SeaPage.values) {
        expect(seaDominants.containsKey(page), isTrue, reason: '$page');
      }
      expect(seaDominants.length, SeaPage.values.length);
    });

    test('all dominants are distinct, even inside a family', () {
      final Set<Color> dominants =
          seaDominants.values.map((SeaDominant d) => d.dominant).toSet();
      expect(dominants.length, SeaPage.values.length);
    });

    test('dominant differs from its accent on every page', () {
      for (final MapEntry<SeaPage, SeaDominant> entry in seaDominants.entries) {
        expect(entry.value.dominant, isNot(entry.value.accent),
            reason: '${entry.key}');
      }
    });

    test('families match the architecture table', () {
      // Home / Import: blue dominant (blue channel wins).
      expect(SeaPage.home.sea.dominant.b,
          greaterThan(SeaPage.home.sea.dominant.r));
      expect(SeaPage.importPage.sea.dominant.b,
          greaterThan(SeaPage.importPage.sea.dominant.r));
      // Import accent is the terracotta stream.
      expect(SeaPage.importPage.sea.accent.r,
          greaterThan(SeaPage.importPage.sea.accent.b));
      // Library / Player / Videos: terracotta family (red wins).
      for (final SeaPage page in [
        SeaPage.library,
        SeaPage.player,
        SeaPage.videos
      ]) {
        expect(page.sea.dominant.r, greaterThan(page.sea.dominant.b),
            reason: '$page');
      }
      // Connect: warm ivory/brown, channels close, warm order.
      final Color connect = SeaPage.connect.sea.dominant;
      expect(connect.r, greaterThanOrEqualTo(connect.g));
      expect(connect.g, greaterThanOrEqualTo(connect.b));
      expect(connect.r - connect.b, lessThan(0.15));
      // Settings: deep black/ivory, darkest sea of all.
      for (final SeaPage page in SeaPage.values) {
        if (page == SeaPage.settings) continue;
        expect(SeaPage.settings.sea.dominant.computeLuminance(),
            lessThan(page.sea.dominant.computeLuminance()),
            reason: 'settings vs $page');
      }
    });

    test('no dominant is bright paper', () {
      for (final MapEntry<SeaPage, SeaDominant> entry in seaDominants.entries) {
        expect(entry.value.dominant.computeLuminance(), lessThan(0.7),
            reason: '${entry.key}');
        expect(entry.value.accent.computeLuminance(), lessThan(0.7),
            reason: '${entry.key} accent');
      }
    });
  });

  group('SeaMorph', () {
    test('starts settled on its page', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      expect(morph.t, 1);
      expect(morph.isMorphing, isFalse);
      expect(morph.dominant, SeaPage.home.sea.dominant);
      expect(morph.accent, SeaPage.home.sea.accent);
    });

    test('morph runs 650ms easeInOutCubic to the new dominant', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      morph.retarget(SeaPage.library);
      expect(morph.t, 0);
      expect(morph.isMorphing, isTrue);
      // No cut: the visible colour is still home at t=0.
      expect(morph.dominant, SeaPage.home.sea.dominant);
      expect(morph.fromDominant, SeaPage.home.sea.dominant);
      expect(morph.toDominant, SeaPage.library.sea.dominant);

      morph.advance(const Duration(milliseconds: 325));
      expect(morph.t, closeTo(0.5, 0.001));
      // Eased with Flutter's easeInOutCubic (midpoint ~0.517).
      expect(
          morph.easedT, closeTo(Curves.easeInOutCubic.transform(0.5), 0.001));
      expect(morph.easedT, closeTo(0.5, 0.02));
      expect(
        morph.dominant,
        Color.lerp(SeaPage.home.sea.dominant, SeaPage.library.sea.dominant,
            morph.easedT),
      );

      morph.advance(const Duration(milliseconds: 325));
      expect(morph.t, 1);
      expect(morph.isMorphing, isFalse);
      expect(morph.dominant, SeaPage.library.sea.dominant);
      expect(morph.accent, SeaPage.library.sea.accent);
    });

    test('advance clamps at completion and ignores non-positive dt', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      morph.retarget(SeaPage.player);
      morph.advance(Duration.zero);
      expect(morph.t, 0);
      morph.advance(const Duration(seconds: 5));
      expect(morph.t, 1);
      expect(morph.dominant, SeaPage.player.sea.dominant);
    });

    test('retargeting the approached page does not restart the morph', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      morph.retarget(SeaPage.library);
      morph.advance(const Duration(milliseconds: 200));
      final double t = morph.t;
      morph.retarget(SeaPage.library);
      expect(morph.t, t);
    });

    test('mid-morph retarget continues from blended colours, no pop', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      morph.retarget(SeaPage.library);
      morph.advance(const Duration(milliseconds: 200));
      final Color visible = morph.dominant;
      morph.retarget(SeaPage.player);
      expect(morph.t, 0);
      expect(morph.dominant, visible);
      expect(morph.fromDominant, visible);
      expect(morph.toDominant, SeaPage.player.sea.dominant);
      morph.advance(SeaMorph.duration);
      expect(morph.dominant, SeaPage.player.sea.dominant);
    });

    test('snapTo swaps instantly (reduce motion)', () {
      final SeaMorph morph = SeaMorph(SeaPage.home);
      morph.retarget(SeaPage.library);
      morph.advance(const Duration(milliseconds: 100));
      morph.snapTo(SeaPage.settings);
      expect(morph.t, 1);
      expect(morph.isMorphing, isFalse);
      expect(morph.dominant, SeaPage.settings.sea.dominant);
    });
  });

  group('SeaFrameThrottle', () {
    test('idle drift is capped at 20fps, morphing paints every frame', () {
      final SeaFrameThrottle throttle = SeaFrameThrottle();
      expect(throttle.shouldPaint(Duration.zero, morphing: false), isTrue);
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 16), morphing: false),
        isFalse,
      );
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 34), morphing: false),
        isFalse,
      );
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 51), morphing: false),
        isTrue,
      );
      // While morphing, even 1ms later paints (display rate).
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 52), morphing: true),
        isTrue,
      );
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 53), morphing: true),
        isTrue,
      );
      // Back to idle: cap applies from the last morph paint.
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 60), morphing: false),
        isFalse,
      );
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 104), morphing: false),
        isTrue,
      );
    });

    test('reset paints immediately (resume from background)', () {
      final SeaFrameThrottle throttle = SeaFrameThrottle();
      throttle.shouldPaint(Duration.zero, morphing: false);
      throttle.reset();
      expect(
        throttle.shouldPaint(const Duration(milliseconds: 1), morphing: false),
        isTrue,
      );
    });
  });

  group('LivingSea widget (fallback)', () {
    testWidgets('pumps the blurred-blob fallback inside a RepaintBoundary',
        (WidgetTester tester) async {
      await tester.pumpWidget(seaApp(SeaPage.home));
      expect(find.byType(LivingSea), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(LivingSea),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      final SeaFallbackPainter painter = fallbackPainterOf(tester);
      expect(painter.dominant, SeaPage.home.sea.dominant);
      expect(painter.accent, SeaPage.home.sea.accent);
      expect(tester.takeException(), isNull);
    });

    testWidgets('page change morphs, then settles on the new dominant',
        (WidgetTester tester) async {
      await tester.pumpWidget(seaApp(SeaPage.home));
      await tester.pumpWidget(seaApp(SeaPage.library));
      await pumpSteps(tester, 200);
      final Color mid = fallbackPainterOf(tester).dominant;
      expect(mid, isNot(SeaPage.home.sea.dominant));
      expect(mid, isNot(SeaPage.library.sea.dominant));

      await pumpSteps(tester, 600);
      expect(fallbackPainterOf(tester).dominant, SeaPage.library.sea.dominant);
      expect(tester.takeException(), isNull);
    });

    testWidgets('reduce motion: static frame, instant dominant swap',
        (WidgetTester tester) async {
      await tester.pumpWidget(seaApp(SeaPage.home, reduceMotion: true));
      final double time = fallbackPainterOf(tester).time;
      await tester.pump(const Duration(seconds: 2));
      expect(fallbackPainterOf(tester).time, time);

      await tester.pumpWidget(seaApp(SeaPage.player, reduceMotion: true));
      await tester.pump();
      expect(fallbackPainterOf(tester).dominant, SeaPage.player.sea.dominant);
      expect(tester.takeException(), isNull);
    });

    testWidgets('every page pumps the fallback without error',
        (WidgetTester tester) async {
      for (final SeaPage page in SeaPage.values) {
        await tester.pumpWidget(seaApp(page));
        await pumpSteps(tester, 700);
        expect(fallbackPainterOf(tester).dominant, page.sea.dominant,
            reason: '$page');
      }
      expect(tester.takeException(), isNull);
    });
  });
}
