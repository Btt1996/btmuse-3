import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/theme/btt_theme.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';
import 'package:btmu/app/widgets/noir_salon.dart';

/// Btmus 3.2 Noir Salon: deterministic covers, the palette, honest counts
/// and the clock greeting.
void main() {
  group('deterministic artwork', () {
    test('same track id, same cover — stable hash, not String.hashCode', () {
      final a = BttArtworkStyle.forSeed('track-123');
      final b = BttArtworkStyle.forSeed('track-123');
      expect(a, b);
      expect(a.paletteIndex, inInclusiveRange(0, bttArtPalettes.length - 1));
    });

    test('a library spreads across palettes and variants', () {
      final styles = [
        for (var i = 0; i < 300; i++) BttArtworkStyle.forSeed('track-$i'),
      ];
      expect(styles.map((s) => s.paletteIndex).toSet().length,
          greaterThanOrEqualTo(9));
      expect(
          styles.map((s) => s.variant).toSet(), BttArtVariant.values.toSet());
    });

    test('empty seed still gets a cover, never a grey square', () {
      expect(BttArtworkStyle.forSeed(null), BttArtworkStyle.forSeed('btmus'));
    });

    test('every variant paints square and wide without error', () {
      for (final variant in BttArtVariant.values) {
        for (final size in [const Size(54, 54), const Size(340, 248)]) {
          final recorder = ui.PictureRecorder();
          BttArtworkPainter(BttArtworkStyle(0, variant))
              .paint(Canvas(recorder), size);
          recorder.endRecording().dispose();
        }
      }
    });

    testWidgets('missing cover renders generated art', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(child: BttArtwork(seed: 'x', size: 80)),
        ),
      );
      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Noir Salon theme', () {
    test('Signature is Noir Salon, id unchanged for stored preferences', () {
      expect(BttThemeVariant.signature.id, 'signature');
      expect(BttThemeVariant.signature.displayName, 'Noir Salon');
      final t = tokensFor(BttThemeVariant.signature);
      expect(t.bgObsidian, const Color(0xFF07050C));
      expect(t.gold, const Color(0xFFE8C98A));
      expect(t.goldDeep, const Color(0xFFC69A58));
      expect(t.textPrimary, const Color(0xFFF4EEE5));
      // The BT monogram gradient survives as jewelry.
      expect(t.accentGradient.colors.length, 3);
    });

    test('Mono and Aurora answer the jewel tokens in their own voice', () {
      final mono = tokensFor(BttThemeVariant.mono);
      final aurora = tokensFor(BttThemeVariant.aurora);
      expect(mono.gold, isNot(tokensFor(BttThemeVariant.signature).gold));
      expect(aurora.gold, isNot(mono.gold));
      BttColors.applyVariant(BttThemeVariant.mono);
      expect(BttColors.gold, mono.gold);
      BttColors.applyVariant(BttThemeVariant.signature);
    });

    test('grain is deterministic and bounded', () {
      const painter = NoirGrainPainter(color: Color(0xFFF0D69E));
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(390, 780));
      recorder.endRecording().dispose();
      expect(painter.shouldRepaint(painter), isFalse);
    });
  });

  test('real counts and durations, honestly formatted', () {
    expect(noirCount(1284), '1,284');
    expect(noirCount(65), '65');
    expect(noirCount(1000000), '1,000,000');
    expect(noirDuration(3521), '58:41');
    expect(noirDuration(0), '');
  });

  test('greeting follows the clock', () {
    expect(salonGreeting(DateTime(2026, 12, 16, 9)).greeting, 'Good morning,');
    expect(
        salonGreeting(DateTime(2026, 12, 16, 14)).greeting, 'Good afternoon,');
    expect(salonGreeting(DateTime(2026, 12, 16, 21)).greeting, 'Good evening,');
    expect(salonGreeting(DateTime(2026, 12, 16, 2)).eyebrow,
        'The night collection');
  });
}
