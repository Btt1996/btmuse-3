// Cover dominant-colour extraction + sea colour-family derivation.
//
// Ahmed's order (2026-12-25): while a song plays, if it has a cover the
// app background takes the cover's dominant colour as a smoothly
// animated fluid; the background is never plain black/white, and it
// inverts with the system setting into a pale version (muted,
// low-glare, NEVER bright white/paper) and a dark version.
//
// The colour maths in this file is pure Dart (no Flutter imports) so
// it is unit-testable with synthetic pixel lists and no bindings:
// [CoverRgb], [dominantFromRgba], [CoverSeaFamily.derive] and the
// contrast helpers. Only the decode step at the bottom touches
// dart:io / dart:ui, and it runs once per track change — never per
// frame, never on the paint path.
//
// Extraction rules:
// * Local artwork file only ([Track.artworkPath] equivalent). An
//   artwork URL is used ONLY if it already points at a local file
//   (file:// URI or absolute path); http(s) artwork is never fetched
//   just to tint the background — Btmus has no on-disk image cache
//   for remote artwork, so there is no cached file to read.
// * Decode downscaled to ~32px, bucketed histogram, results cached
//   per track id + artwork reference (see [CoverColourCache]).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// An opaque sRGB colour, channels 0..255. Flutter-free on purpose;
/// callers convert to/from `Color` at the widget boundary.
class CoverRgb {
  const CoverRgb(this.r, this.g, this.b);

  final int r;
  final int g;
  final int b;

  /// BT V2 identity anchors (bt_flow_tokens.dart values, duplicated as
  /// plain ints so this file stays Flutter-free).
  static const CoverRgb ivory = CoverRgb(0xFA, 0xF9, 0xF5);
  static const CoverRgb deepInk = CoverRgb(0x05, 0x21, 0x38);
  static const CoverRgb deepSeaDeep = CoverRgb(0x03, 0x17, 0x28);
  static const CoverRgb deepSea = CoverRgb(0x05, 0x21, 0x38);
  static const CoverRgb deepSeaHighlight = CoverRgb(0x08, 0x2A, 0x45);
  static const CoverRgb crimson = CoverRgb(0x6D, 0x17, 0x2A);
  static const CoverRgb crimsonBright = CoverRgb(0x8B, 0x19, 0x2E);

  /// Warm ivory-neutral the pale family is desaturated toward, so the
  /// pale sea stays a muted in-between fluid instead of a pastel.
  static const CoverRgb warmNeutral = CoverRgb(0xD1, 0xC7, 0xB3);

  /// WCAG relative luminance, 0 (black) .. 1 (white).
  double get luminance {
    double linearise(int channel) {
      final double c = channel / 255.0;
      return c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * linearise(r) +
        0.7152 * linearise(g) +
        0.0722 * linearise(b);
  }

  /// WCAG contrast ratio against [other], 1..21.
  double contrastAgainst(CoverRgb other) {
    final double a = luminance;
    final double b = other.luminance;
    final double hi = math.max(a, b);
    final double lo = math.min(a, b);
    return (hi + 0.05) / (lo + 0.05);
  }

  CoverRgb mix(CoverRgb other, double t) {
    final double k = t.clamp(0.0, 1.0);
    int channel(int a, int b) => (a + (b - a) * k).round().clamp(0, 255);
    return CoverRgb(
        channel(r, other.r), channel(g, other.g), channel(b, other.b));
  }

  CoverHsl toHsl() {
    final double rf = r / 255.0;
    final double gf = g / 255.0;
    final double bf = b / 255.0;
    final double maxC = math.max(rf, math.max(gf, bf));
    final double minC = math.min(rf, math.min(gf, bf));
    final double lightness = (maxC + minC) / 2;
    final double delta = maxC - minC;
    if (delta == 0) return CoverHsl(0, 0, lightness);
    final double saturation =
        lightness > 0.5 ? delta / (2 - maxC - minC) : delta / (maxC + minC);
    double hue;
    if (maxC == rf) {
      hue = 60 * (((gf - bf) / delta) % 6);
    } else if (maxC == gf) {
      hue = 60 * ((bf - rf) / delta + 2);
    } else {
      hue = 60 * ((rf - gf) / delta + 4);
    }
    if (hue < 0) hue += 360;
    return CoverHsl(hue, saturation.clamp(0.0, 1.0), lightness);
  }

  @override
  bool operator ==(Object other) =>
      other is CoverRgb && other.r == r && other.g == g && other.b == b;

  @override
  int get hashCode => Object.hash(r, g, b);

  @override
  String toString() {
    String hex(int channel) => channel.toRadixString(16).padLeft(2, '0');
    return '#${hex(r)}${hex(g)}${hex(b)}';
  }
}

/// HSL colour: hue 0..360, saturation/lightness 0..1.
class CoverHsl {
  const CoverHsl(this.hue, this.saturation, this.lightness);

  final double hue;
  final double saturation;
  final double lightness;

  CoverRgb toRgb() {
    final double h = hue % 360;
    final double s = saturation.clamp(0.0, 1.0);
    final double l = lightness.clamp(0.0, 1.0);
    final double c = (1 - (2 * l - 1).abs()) * s;
    final double x = c * (1 - ((h / 60) % 2 - 1).abs());
    final double m = l - c / 2;
    double rf, gf, bf;
    if (h < 60) {
      rf = c;
      gf = x;
      bf = 0;
    } else if (h < 120) {
      rf = x;
      gf = c;
      bf = 0;
    } else if (h < 180) {
      rf = 0;
      gf = c;
      bf = x;
    } else if (h < 240) {
      rf = 0;
      gf = x;
      bf = c;
    } else if (h < 300) {
      rf = x;
      gf = 0;
      bf = c;
    } else {
      rf = c;
      gf = 0;
      bf = x;
    }
    int channel(double v) => ((v + m) * 255).round().clamp(0, 255);
    return CoverRgb(channel(rf), channel(gf), channel(bf));
  }
}

/// Dominant colour of an RGBA pixel buffer (4 bytes/pixel, row-major),
/// or null when there is nothing opaque to judge.
///
/// Bucketed histogram (4 bits/channel = 4096 buckets), each pixel
/// weighted by alpha with a mild saturation boost so a vivid subject
/// is not drowned by a flat backdrop of similar area. Near-black,
/// near-white and low-saturation pixels are ignored — they are
/// usually borders/letterboxing/text — UNLESS the cover is truly
/// monochrome, in which case every opaque pixel counts and the
/// dominant is honestly grey/black/white (the family derivation then
/// tints it into the deep-sea hue so the sea never goes plain).
CoverRgb? dominantFromRgba(List<int> rgba) {
  final int pixelCount = rgba.length ~/ 4;
  if (pixelCount == 0) return null;

  // First pass: how much of the cover is "eligible" colour?
  int opaque = 0;
  int eligible = 0;
  for (int i = 0; i < pixelCount; i++) {
    final int o = i * 4;
    if (rgba[o + 3] < 128) continue;
    opaque++;
    if (_isEligible(rgba[o], rgba[o + 1], rgba[o + 2])) eligible++;
  }
  if (opaque == 0) return null;
  // Monochrome cover: too little eligible colour to trust the filter.
  final bool monochrome = eligible < math.max(8, opaque * 0.02);

  final Map<int, _Bucket> buckets = <int, _Bucket>{};
  for (int i = 0; i < pixelCount; i++) {
    final int o = i * 4;
    final int alpha = rgba[o + 3];
    if (alpha < 128) continue;
    final int r = rgba[o];
    final int g = rgba[o + 1];
    final int b = rgba[o + 2];
    if (!monochrome && !_isEligible(r, g, b)) continue;
    final double saturation = CoverRgb(r, g, b).toHsl().saturation;
    final double weight = (alpha / 255.0) * (0.55 + 0.45 * saturation);
    final int key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final _Bucket bucket = buckets.putIfAbsent(key, _Bucket.new);
    bucket.weight += weight;
    bucket.r += r * weight;
    bucket.g += g * weight;
    bucket.b += b * weight;
  }
  if (buckets.isEmpty) return null;

  _Bucket? best;
  for (final _Bucket bucket in buckets.values) {
    if (best == null || bucket.weight > best.weight) best = bucket;
  }
  final _Bucket winner = best!;
  int channel(double sum) => (sum / winner.weight).round().clamp(0, 255);
  return CoverRgb(channel(winner.r), channel(winner.g), channel(winner.b));
}

bool _isEligible(int r, int g, int b) {
  final CoverHsl hsl = CoverRgb(r, g, b).toHsl();
  // Near-black / near-white extremes and washed-out greys do not get
  // to name the sea when the cover has real colour elsewhere.
  if (hsl.lightness < 0.06 || hsl.lightness > 0.94) return false;
  if (hsl.saturation < 0.12) return false;
  return true;
}

class _Bucket {
  double weight = 0;
  double r = 0;
  double g = 0;
  double b = 0;
}

/// A cover colour expanded into the sea's three relatives.
///
/// * [deep] — the dark current / field floor.
/// * [base] — the dominant liquid (what text mostly sits over).
/// * [highlight] — the pale crest / accent liquid.
///
/// Dark derivation clamps saturation/lightness so ivory text keeps
/// >= 4.5:1 contrast on [base] and >= 3:1 on [highlight]. Pale
/// derivation lightens + desaturates toward [CoverRgb.warmNeutral]
/// into a muted in-between fluid: [base] luminance stays well under
/// near-white, and deep-ink text keeps >= 4.5:1 on it. A monochrome
/// cover borrows the deep-sea hue at low saturation instead of
/// turning the background plain grey/black/white.
class CoverSeaFamily {
  const CoverSeaFamily({
    required this.deep,
    required this.base,
    required this.highlight,
    required this.dark,
  });

  final CoverRgb deep;
  final CoverRgb base;
  final CoverRgb highlight;

  /// True for the dark-system family, false for the pale one.
  final bool dark;

  /// Hard ceiling for pale colours: muted fluid, never bright paper.
  /// (Ivory #FAF9F5 luminance is ~0.95; pale sea stays <= 0.62.)
  static const double paleLuminanceCeiling = 0.62;

  factory CoverSeaFamily.derive(CoverRgb cover, {required bool dark}) {
    CoverHsl hsl = cover.toHsl();
    if (hsl.saturation < 0.10) {
      // Monochrome cover: keep it honest but tinted — deep-sea hue,
      // low saturation, cover's own lightness band.
      hsl = CoverHsl(205, 0.16, hsl.lightness);
    }
    final double hue = hsl.hue;
    if (dark) {
      final double sat = hsl.saturation.clamp(0.30, 0.62);
      double light = hsl.lightness.clamp(0.17, 0.30);
      CoverRgb base = CoverHsl(hue, sat, light).toRgb();
      // Contrast clamp: darken until ivory text is readable.
      while (base.contrastAgainst(CoverRgb.ivory) < 4.5 && light > 0.08) {
        light -= 0.02;
        base = CoverHsl(hue, sat, light).toRgb();
      }
      final CoverRgb deep = CoverHsl(
        hue,
        (sat * 1.05).clamp(0.0, 0.66),
        (light * 0.55).clamp(0.07, 0.16),
      ).toRgb();
      double hlLight = (light + 0.15).clamp(0.30, 0.44);
      final double hlSat = (sat * 0.85).clamp(0.24, 0.55);
      CoverRgb highlight = CoverHsl(hue, hlSat, hlLight).toRgb();
      while (
          highlight.contrastAgainst(CoverRgb.ivory) < 3.0 && hlLight > 0.20) {
        hlLight -= 0.02;
        highlight = CoverHsl(hue, hlSat, hlLight).toRgb();
      }
      return CoverSeaFamily(
          deep: deep, base: base, highlight: highlight, dark: true);
    }

    // Pale: fluid in-between. Lightened and desaturated toward the
    // warm neutral; lightness is capped so it can never approach
    // bright white/paper, however pale the cover is.
    final double sat = hsl.saturation.clamp(0.20, 0.42);
    double light = hsl.lightness.clamp(0.60, 0.72);
    CoverRgb base =
        CoverHsl(hue, sat, light).toRgb().mix(CoverRgb.warmNeutral, 0.22);
    // Contrast clamp: lighten (within the cap) until deep ink reads.
    int steps = 0;
    while (base.contrastAgainst(CoverRgb.deepInk) < 4.5 && steps < 10) {
      light += 0.02;
      base = CoverHsl(hue, sat, light).toRgb().mix(CoverRgb.warmNeutral, 0.22);
      steps++;
    }
    final CoverRgb deep = CoverHsl(
      hue,
      (sat * 1.1).clamp(0.22, 0.48),
      (light - 0.16).clamp(0.48, 0.58),
    ).toRgb().mix(CoverRgb.warmNeutral, 0.15);
    CoverRgb highlight = CoverHsl(
      hue,
      (sat * 0.8).clamp(0.16, 0.36),
      (light + 0.08).clamp(0.68, 0.78),
    ).toRgb().mix(CoverRgb.warmNeutral, 0.25);
    // Belt and braces: the pale ceiling holds even for odd inputs.
    if (highlight.luminance > paleLuminanceCeiling) {
      highlight = highlight.mix(deep, 0.35);
    }
    if (base.luminance > paleLuminanceCeiling) {
      base = base.mix(deep, 0.35);
    }
    return CoverSeaFamily(
        deep: deep, base: base, highlight: highlight, dark: false);
  }

  /// No cover (or no track colour): the Btmus deep-sea field in dark,
  /// its pale in-between inversion in light. Dark uses the exact V2
  /// tokens; pale derives from the deep-sea highlight so both
  /// versions are recognisably the same sea.
  factory CoverSeaFamily.deepSea({required bool dark}) {
    if (dark) {
      return const CoverSeaFamily(
        deep: CoverRgb.deepSeaDeep,
        base: CoverRgb.deepSea,
        highlight: CoverRgb.deepSeaHighlight,
        dark: true,
      );
    }
    return CoverSeaFamily.derive(CoverRgb.deepSeaHighlight, dark: false);
  }
}

/// The local file artwork can be read from, or null. [artworkPath]
/// wins; [artworkUrl] only counts when it already is a local file
/// (file:// URI or absolute path) — remote artwork is never fetched
/// just to tint the background.
File? localArtworkFile({String? artworkPath, String? artworkUrl}) {
  if (artworkPath != null && artworkPath.isNotEmpty) {
    return File(artworkPath);
  }
  if (artworkUrl == null || artworkUrl.isEmpty) return null;
  if (artworkUrl.startsWith('file://')) {
    try {
      return File.fromUri(Uri.parse(artworkUrl));
    } catch (_) {
      return null;
    }
  }
  if (artworkUrl.startsWith('/')) return File(artworkUrl);
  return null;
}

/// Decode [file] downscaled and return its dominant colour, or null
/// when the file is missing/unreadable/not an image. Async, once per
/// track change; the 32px decode keeps it off the frame path.
/// Hard ceiling on artwork bytes read for colour extraction. Scan
/// covers are capped at 500 KB (cover_sources.dart); an extracted
/// embedded cover can be larger, but anything past this is not worth
/// holding in RAM just to tint a background (crash audit 2026-12-25:
/// readAsBytes on an unbounded file was a jetsam risk per skip).
const int coverColourMaxBytes = 8 * 1024 * 1024;

Future<CoverRgb?> extractDominantColour(File file) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    final int length = await file.length();
    if (length <= 0 || length > coverColourMaxBytes) return null;
    final Uint8List bytes = await file.readAsBytes();
    if (bytes.isEmpty) return null;
    codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 32,
      targetHeight: 32,
      allowUpscaling: false,
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    image = frame.image;
    final ByteData? data =
        await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    return dominantFromRgba(data.buffer.asUint8List());
  } catch (_) {
    // Unreadable cover: the sea keeps its deep-sea field.
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// Per-track dominant-colour cache. Keyed by track id + artwork
/// reference so a re-scanned cover (new path) re-extracts while
/// replaying the same track is instant. In-flight extractions are
/// shared; failures cache as null so a broken cover is not retried
/// on every rebuild. Bounded: oldest entries fall out past [capacity].
class CoverColourCache {
  CoverColourCache({this.capacity = 96});

  static final CoverColourCache instance = CoverColourCache();

  final int capacity;
  final Map<String, Future<CoverRgb?>> _entries = <String, Future<CoverRgb?>>{};

  static String keyFor({
    required String trackId,
    String? artworkPath,
    String? artworkUrl,
  }) =>
      '$trackId|${artworkPath ?? artworkUrl ?? ''}';

  /// Cached/in-flight colour for a track, extracting once if needed.
  /// Tracks with no local artwork resolve to null without any I/O.
  Future<CoverRgb?> colourFor({
    required String trackId,
    String? artworkPath,
    String? artworkUrl,
  }) {
    final String key = keyFor(
        trackId: trackId, artworkPath: artworkPath, artworkUrl: artworkUrl);
    final Future<CoverRgb?>? existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing; // refresh recency
      return existing;
    }
    final File? file =
        localArtworkFile(artworkPath: artworkPath, artworkUrl: artworkUrl);
    final Future<CoverRgb?> future = file == null
        ? Future<CoverRgb?>.value(null)
        : extractDominantColour(file);
    _entries[key] = future;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return future;
  }

  /// Drop every cached colour for [trackId]. Called when a new cover
  /// is saved for a track (item 5): the artwork path is versioned on
  /// save, but a same-path overwrite from any other path must not
  /// leave the sea tinted by the old cover.
  void invalidateTrack(String trackId) {
    _entries.removeWhere((key, _) => key.startsWith('$trackId|'));
  }

  void clear() => _entries.clear();
}
