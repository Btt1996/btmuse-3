// Cover dominant-colour extraction + sea family derivation
// (Ahmed 2026-12-25: cover-coloured fluid background, pale/dark
// system inversion, pale never bright white/paper).
//
// Pure maths on synthetic pixel lists — no image files, no network.
import 'package:btmu/app/sea/cover_colour.dart';
import 'package:flutter_test/flutter_test.dart';

/// RGBA buffer of [count] pixels of one colour.
List<int> solid(int r, int g, int b, int count, {int a = 255}) =>
    <int>[for (int i = 0; i < count; i++) ...<int>[r, g, b, a]];

List<int> mixPixels(List<(int, int, int, int)> parts) => <int>[
      for (final (int r, int g, int b, int count) in parts)
        ...solid(r, g, b, count),
    ];

void main() {
  group('dominantFromRgba (bucketed histogram)', () {
    test('solid cover is its own dominant', () {
      expect(dominantFromRgba(solid(20, 140, 160, 100)),
          const CoverRgb(20, 140, 160));
    });

    test('majority colour wins over a vivid minority', () {
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (30, 80, 200, 700), // blue field
        (220, 40, 40, 300), // red subject
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.b, greaterThan(dominant.r));
      expect(dominant.b, closeTo(200, 16));
    });

    test('white border / black letterbox do not name the sea', () {
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (250, 250, 250, 400),
        (5, 5, 5, 300),
        (16, 120, 90, 300), // the actual cover colour
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.g, greaterThan(dominant.r));
      expect(dominant.g, closeTo(120, 16));
    });

    test('low-saturation backdrop yields to the saturated subject', () {
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (140, 138, 135, 600), // warm grey backdrop
        (200, 60, 30, 400), // terracotta subject
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.r, greaterThan(dominant.b + 60));
    });

    test('truly monochrome cover stays honest grey', () {
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (128, 128, 128, 600),
        (90, 90, 90, 400),
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.r, dominant.g);
      expect(dominant.g, dominant.b);
      expect(dominant.r, inInclusiveRange(100, 140));
    });

    test('near-black cover with a small colour mark uses the mark', () {
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (8, 8, 10, 900),
        (180, 30, 60, 100),
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.r, greaterThan(120));
    });

    test('empty and fully transparent buffers have no dominant', () {
      expect(dominantFromRgba(const <int>[]), isNull);
      expect(dominantFromRgba(solid(200, 0, 0, 50, a: 0)), isNull);
      expect(dominantFromRgba(solid(200, 0, 0, 50, a: 100)), isNull);
    });

    test('neighbouring shades bucket together', () {
      // Two close blues split across adjacent buckets still beat a
      // single smaller red bucket in aggregate weight per bucket
      // only if each blue bucket alone is bigger — here each is.
      final CoverRgb? dominant = dominantFromRgba(mixPixels([
        (32, 96, 192, 400),
        (40, 104, 200, 400),
        (210, 50, 50, 200),
      ]));
      expect(dominant, isNotNull);
      expect(dominant!.b, greaterThan(160));
    });
  });

  group('CoverSeaFamily.derive — dark', () {
    const List<CoverRgb> covers = [
      CoverRgb(200, 30, 40), // red
      CoverRgb(30, 80, 200), // blue
      CoverRgb(240, 200, 30), // yellow (hardest for ivory text)
      CoverRgb(20, 160, 80), // green
      CoverRgb(240, 150, 180), // pink
      CoverRgb(245, 245, 245), // white cover
      CoverRgb(10, 10, 12), // black cover
      CoverRgb(128, 128, 128), // grey cover
    ];

    test('ivory text stays readable on base and highlight', () {
      for (final CoverRgb cover in covers) {
        final CoverSeaFamily family =
            CoverSeaFamily.derive(cover, dark: true);
        expect(family.base.contrastAgainst(CoverRgb.ivory),
            greaterThanOrEqualTo(4.5),
            reason: 'base for $cover');
        expect(family.highlight.contrastAgainst(CoverRgb.ivory),
            greaterThanOrEqualTo(3.0),
            reason: 'highlight for $cover');
        expect(family.deep.luminance, lessThan(family.base.luminance),
            reason: 'deep darker than base for $cover');
        expect(family.base.luminance, lessThan(family.highlight.luminance),
            reason: 'highlight lighter than base for $cover');
      }
    });

    test('saturated cover hue survives into the family', () {
      final CoverSeaFamily family =
          CoverSeaFamily.derive(const CoverRgb(200, 30, 40), dark: true);
      final double hue = family.base.toHsl().hue;
      expect(hue, anyOf(lessThan(20), greaterThan(340)));
    });

    test('monochrome cover borrows deep-sea tint, never plain grey', () {
      final CoverSeaFamily family =
          CoverSeaFamily.derive(const CoverRgb(128, 128, 128), dark: true);
      expect(family.base.b, greaterThan(family.base.r));
      expect(family.base.luminance, lessThan(0.2));
    });
  });

  group('CoverSeaFamily.derive — pale (system light)', () {
    const List<CoverRgb> covers = [
      CoverRgb(200, 30, 40),
      CoverRgb(30, 80, 200),
      CoverRgb(240, 200, 30),
      CoverRgb(245, 245, 245),
      CoverRgb(10, 10, 12),
      CoverRgb(220, 215, 200), // already-pale cover
    ];

    test('pale is a muted in-between fluid, never near-white', () {
      for (final CoverRgb cover in covers) {
        final CoverSeaFamily family =
            CoverSeaFamily.derive(cover, dark: false);
        for (final CoverRgb colour in [
          family.deep,
          family.base,
          family.highlight
        ]) {
          expect(colour.luminance,
              lessThanOrEqualTo(CoverSeaFamily.paleLuminanceCeiling),
              reason: '$colour for $cover');
          expect(colour.r, lessThan(240), reason: '$colour for $cover');
          expect(colour.g, lessThan(240), reason: '$colour for $cover');
          expect(colour.b, lessThan(240), reason: '$colour for $cover');
        }
        // In-between: clearly lighter than the dark family, clearly
        // darker than paper.
        expect(family.base.luminance, greaterThan(0.15),
            reason: 'base for $cover');
      }
    });

    test('deep-ink text stays readable on the pale base', () {
      for (final CoverRgb cover in covers) {
        final CoverSeaFamily family =
            CoverSeaFamily.derive(cover, dark: false);
        expect(family.base.contrastAgainst(CoverRgb.deepInk),
            greaterThanOrEqualTo(4.5),
            reason: 'base for $cover');
        expect(family.highlight.contrastAgainst(CoverRgb.deepInk),
            greaterThanOrEqualTo(4.5),
            reason: 'highlight for $cover');
        expect(family.deep.luminance, lessThan(family.base.luminance),
            reason: 'deep darker than base for $cover');
      }
    });

    test('pale and dark are the same hue family inverted', () {
      const CoverRgb cover = CoverRgb(30, 80, 200);
      final CoverSeaFamily dark = CoverSeaFamily.derive(cover, dark: true);
      final CoverSeaFamily pale = CoverSeaFamily.derive(cover, dark: false);
      expect(pale.base.luminance, greaterThan(dark.base.luminance));
      expect(
        (pale.base.toHsl().hue - dark.base.toHsl().hue).abs(),
        lessThan(25),
      );
    });
  });

  group('CoverSeaFamily.deepSea (no cover)', () {
    test('dark is the exact Btmus deep-sea tokens', () {
      final CoverSeaFamily family = CoverSeaFamily.deepSea(dark: true);
      expect(family.deep, CoverRgb.deepSeaDeep);
      expect(family.base, CoverRgb.deepSea);
      expect(family.highlight, CoverRgb.deepSeaHighlight);
      expect(family.base.contrastAgainst(CoverRgb.ivory),
          greaterThanOrEqualTo(4.5));
    });

    test('pale deep-sea is muted, readable, never near-white', () {
      final CoverSeaFamily family = CoverSeaFamily.deepSea(dark: false);
      expect(family.base.luminance,
          lessThanOrEqualTo(CoverSeaFamily.paleLuminanceCeiling));
      expect(family.base.contrastAgainst(CoverRgb.deepInk),
          greaterThanOrEqualTo(4.5));
      expect(family.base.b, greaterThan(family.base.r));
    });
  });

  group('localArtworkFile (never network-fetch for colour)', () {
    test('artworkPath wins', () {
      expect(
        localArtworkFile(
                artworkPath: '/music/cover.jpg',
                artworkUrl: 'https://example.com/c.jpg')
            ?.path,
        '/music/cover.jpg',
      );
    });

    test('remote artwork URL is not fetched', () {
      expect(
          localArtworkFile(artworkUrl: 'https://example.com/c.jpg'), isNull);
      expect(localArtworkFile(artworkUrl: 'http://example.com/c.jpg'),
          isNull);
    });

    test('already-local URL forms resolve to files', () {
      expect(localArtworkFile(artworkUrl: 'file:///music/c.jpg')?.path,
          '/music/c.jpg');
      expect(localArtworkFile(artworkUrl: '/music/c.jpg')?.path,
          '/music/c.jpg');
    });

    test('nothing in, nothing out', () {
      expect(localArtworkFile(), isNull);
      expect(localArtworkFile(artworkPath: '', artworkUrl: ''), isNull);
    });
  });

  group('CoverColourCache', () {
    test('no local artwork resolves null without I/O', () async {
      final CoverColourCache cache = CoverColourCache();
      expect(
        await cache.colourFor(
            trackId: 't1', artworkUrl: 'https://example.com/c.jpg'),
        isNull,
      );
      expect(await cache.colourFor(trackId: 't2'), isNull);
    });

    test('same track + artwork shares one extraction future', () {
      final CoverColourCache cache = CoverColourCache();
      final Future<CoverRgb?> first = cache.colourFor(
          trackId: 't1', artworkPath: '/nonexistent/cover.jpg');
      final Future<CoverRgb?> second = cache.colourFor(
          trackId: 't1', artworkPath: '/nonexistent/cover.jpg');
      expect(identical(first, second), isTrue);
      // A re-scanned cover (new path) is a new extraction.
      final Future<CoverRgb?> rescanned = cache.colourFor(
          trackId: 't1', artworkPath: '/nonexistent/cover2.jpg');
      expect(identical(first, rescanned), isFalse);
    });

    test('missing artwork file resolves null, cached', () async {
      final CoverColourCache cache = CoverColourCache();
      expect(
        await cache.colourFor(
            trackId: 't1', artworkPath: '/nonexistent/cover.jpg'),
        isNull,
      );
    });
  });

  group('colour maths helpers', () {
    test('contrast black/white is 21, self is 1', () {
      expect(
          const CoverRgb(0, 0, 0)
              .contrastAgainst(const CoverRgb(255, 255, 255)),
          closeTo(21, 0.01));
      expect(
          CoverRgb.ivory.contrastAgainst(CoverRgb.ivory), closeTo(1, 0.001));
    });

    test('HSL round-trips saturated colours', () {
      for (final CoverRgb colour in const [
        CoverRgb(200, 30, 40),
        CoverRgb(30, 80, 200),
        CoverRgb(20, 160, 80),
        CoverRgb(240, 200, 30),
      ]) {
        final CoverRgb back = colour.toHsl().toRgb();
        expect((back.r - colour.r).abs(), lessThanOrEqualTo(1));
        expect((back.g - colour.g).abs(), lessThanOrEqualTo(1));
        expect((back.b - colour.b).abs(), lessThanOrEqualTo(1));
      }
    });
  });
}
