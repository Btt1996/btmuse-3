// Btmus 4.0 Lane A — liquid-island artwork (design v2): the exact
// blob geometry, Ahmed's 55/25/18/2 pour, deterministic seeding.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:btmu/app/widgets/btt_artwork.dart';

void main() {
  group('liquid island seeding', () {
    test('same seed, same island — palette, variant and blob wobble', () {
      final a = BttArtworkStyle.forSeed('track-123');
      final b = BttArtworkStyle.forSeed('track-123');
      expect(a, b);
      expect(a.radiusWobble, b.radiusWobble);
      expect(a.radiusWobble.length, 8);
      for (final w in a.radiusWobble) {
        expect(w, inInclusiveRange(0.90, 1.10));
      }
    });

    test('different songs pour differently', () {
      final styles = [
        for (var i = 0; i < 60; i++) BttArtworkStyle.forSeed('song-$i'),
      ];
      expect(styles.toSet().length, greaterThan(40));
      expect(styles.map((s) => s.paletteIndex).toSet().length,
          greaterThanOrEqualTo(8));
    });
  });

  group('the pour (55 dominant / 25 fixed pale / 18 accent / 2 red)', () {
    test('fixed pale liquid and Nintendo Red are single tokens', () {
      expect(kBttFixedPaleLiquid, const Color(0xFFE5E1D6));
      // Pending Ahmed's hex confirmation; one token to change.
      expect(kBttNintendoRed, const Color(0xFFE60012));
    });

    test('no dominant is bright paper; every island sits dark', () {
      for (final palette in bttArtPalettes) {
        expect(palette.mid.computeLuminance(), lessThan(0.35),
            reason: 'dominant $palette must not read as paper');
        expect(palette.deep.computeLuminance(), lessThan(0.12));
        expect(palette.glow, isNot(palette.mid));
      }
    });

    test('the red droplet never covers the centre note', () {
      for (final variant in BttArtVariant.values) {
        final style = BttArtworkStyle(0, variant);
        final d = (style.dropletCentre - const Offset(0.5, 0.5)).distance;
        expect(d, greaterThan(0.18));
      }
    });
  });

  group('island geometry', () {
    test('v2 blob: wide top-right, corners cut, centre solid', () {
      final path = bttIslandPath(
          const Size(100, 100), const BttArtworkStyle(0, BttArtVariant.silk));
      expect(path.contains(const Offset(50, 50)), isTrue);
      // Top edge runs long toward the wide top-right corner.
      expect(path.contains(const Offset(80, 16)), isTrue);
      // The organic corners are cut away, never a rectangle.
      expect(path.contains(const Offset(3, 3)), isFalse);
      expect(path.contains(const Offset(97, 97)), isFalse);
      expect(path.getBounds(), const Rect.fromLTWH(0, 0, 100, 100));
    });

    test('every palette and variant paints at thumb, island and wide', () {
      for (var i = 0; i < bttArtPalettes.length; i++) {
        for (final variant in BttArtVariant.values) {
          for (final size in [
            const Size(48, 48),
            const Size(56, 56),
            const Size(292, 292),
            const Size(340, 248),
          ]) {
            final recorder = ui.PictureRecorder();
            BttArtworkPainter(BttArtworkStyle(i, variant, shapeSeed: i * 7 + 1))
                .paint(Canvas(recorder), size);
            recorder.endRecording().dispose();
          }
        }
      }
    });
  });

  testWidgets('missing cover renders the generated island', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: BttArtwork(seed: 'x', size: 104, shadow: true)),
      ),
    );
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unreadable real cover falls back to the island', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: BttArtwork(
            artworkPath: '/nonexistent/cover.jpg',
            seed: 'y',
            size: 104,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
