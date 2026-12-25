// Btmus 4.0 — artwork as a liquid island (design v2, Ahmed-approved).
//
// A song with no embedded cover wears a generated island: the exact v2
// organic blob (`border-radius: 34% 66% 58% 42% / 44% 38% 62% 56%`,
// wider top-right) poured in Ahmed's proportions over a dark base —
// ~52% one dominant BT liquid, ~25% the fixed pale ivory/grey-brown
// liquid at low strength, ~18% a second palette liquid pooled in one
// corner, ~2% a tiny crimson (#8B192E) droplet — with a highlight sheen
// top-left and a tiny white music note painted at the centre (a path,
// never a font glyph, so goldens cannot tofu). Never bright paper:
// no palette is ivory-dominant, the pale liquid only ever softens.
//
// Seeded deterministically by the track id (FNV-1a, never
// [String.hashCode]): the hash picks the dominant/accent palette, the
// accent corner + note kind (variant slot), and a small blob wobble
// around the v2 radii. Same seed, same island, on every phone and
// launch. Real embedded artwork is shown as-is, clipped to the same
// island shape — no note, no colour grade over a real cover.
//
// Painting is gradients and paths only, each island in its own
// [RepaintBoundary]; real covers decode at display size. The optional
// drop shadow is one blurred blob path behind the island, painted
// only when a caller asks for it (player, track rows).
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:btmu/app/perf/resource_mode.dart';
import 'package:btmu/app/theme/btt_theme.dart';

/// Decode-capped cover provider (crash audit 2026-12-25, items
/// 6/11): BOTH dimensions are capped with [ResizeImagePolicy.fit].
/// The old cacheWidth-only decode preserved aspect ratio, so a tall
/// cover (e.g. 500x8000) decoded to cacheWidth x ~16000 — a single
/// ~70 MB bitmap on the player, per skip. Fit-policy keeps aspect
/// inside the box, so square covers decode exactly as before.
ImageProvider bttCoverProvider(ImageProvider base, int capPx) =>
    ResizeImage(base,
        width: capPx, height: capPx, policy: ResizeImagePolicy.fit);

/// One liquid-island recipe.
///
/// [deep] is the dark base under the pour, [mid] is the dominant
/// liquid (~52% of the island), [colour] is its lit face, [glow] is
/// the second palette liquid pooled in one corner (~18%), and
/// [light] tints the player's room glow. The fixed pale liquid
/// (~25%) and the red droplet (~5%) are the same on every island:
/// [kBttFixedPaleLiquid] and [kBttCrimsonCurrent].
class BttArtPalette {
  final Color deep;
  final Color mid;
  final Color colour;
  final Color glow;
  final Color light;

  const BttArtPalette(this.deep, this.mid, this.colour, this.glow, this.light);
}

/// The fixed pale liquid: the same ivory/grey-brown on every island,
/// poured at low strength over ~25% of it. Never changes per song.
const kBttFixedPaleLiquid = Color(0xFFE5E1D6);

/// The crimson liquid current (~5% of every island, never a
/// drop/badge): BtFlowColors.crimsonBright #8B192E, the alternate-icon
/// red. Change this one token and every island follows.
const kBttCrimsonCurrent = Color(0xFF8B192E);

/// The BT liquid set from design v2 — terracotta, BT blue, night
/// harbour, warm brown, steel pale blue — combined dominant-first,
/// every dominant dark or mid-toned so the island sits on its dark
/// base and never reads as bright paper. A library spreads across
/// the pairings without ever leaving the BT palette.
const bttArtPalettes = <BttArtPalette>[
  // Terracotta dominant, BT blue pooled in the corner (cov-terra).
  BttArtPalette(Color(0xFF5F2317), Color(0xFFC04D36), Color(0xFFD51240),
      Color(0xFF6D2797), Color(0xFFF3C6B4)),
  // BT blue dominant, terracotta pooled low (cov-blue).
  BttArtPalette(Color(0xFF06384D), Color(0xFF6D2797), Color(0xFF2A9BC4),
      Color(0xFFC04D36), Color(0xFFBFE9F7)),
  // Night harbour dominant, bright BT blue in the corner; the pale
  // fixed liquid carries the moonlight cov-night had as its accent.
  BttArtPalette(Color(0xFF101010), Color(0xFF06384D), Color(0xFF0D6D99),
      Color(0xFF9B2D86), Color(0xFFBFE9F7)),
  // Warm brown dominant, BT blue accent.
  BttArtPalette(Color(0xFF2E2620), Color(0xFF6B5B4A), Color(0xFF9A8871),
      Color(0xFF6D2797), Color(0xFFE5E1D6)),
  // Steel pale-blue dominant (deepened, never paper), terracotta.
  BttArtPalette(Color(0xFF23485E), Color(0xFF4E86A8), Color(0xFF8CBED4),
      Color(0xFFC04D36), Color(0xFFDFF3FA)),
  // Lit terracotta dominant, deep BT blue accent.
  BttArtPalette(Color(0xFF6E2A1B), Color(0xFFD96A4A), Color(0xFFF0A58C),
      Color(0xFF06384D), Color(0xFFFFE3D6)),
  // Bright BT blue dominant, lit terracotta accent.
  BttArtPalette(Color(0xFF06384D), Color(0xFF9B2D86), Color(0xFFB56CE0),
      Color(0xFFD51240), Color(0xFFDFF3FA)),
  // Night harbour dominant, terracotta ember in the corner.
  BttArtPalette(Color(0xFF0A0A09), Color(0xFF06384D), Color(0xFF0D6D99),
      Color(0xFFD51240), Color(0xFFBFE9F7)),
  // Dark warm brown dominant, pale-blue accent.
  BttArtPalette(Color(0xFF241C16), Color(0xFF57493A), Color(0xFF8A7967),
      Color(0xFFB56CE0), Color(0xFFE5E1D6)),
  // Deep terracotta dominant, pale-blue accent.
  BttArtPalette(Color(0xFF4A1E12), Color(0xFFA8432E), Color(0xFFD51240),
      Color(0xFF8CBED4), Color(0xFFF3C6B4)),
];

/// Island variation slot, kept from the pre-v2 cover system so stored
/// seeds and callers stay valid. A slot now picks the accent corner
/// and the centre note (single / beamed pair), not a composition:
/// every slot is the same liquid island, differently poured.
enum BttArtVariant { silk, eclipse, dunes, arches, waves, disc }

/// Where the 18% accent liquid pools, per variant slot. v2 pours it
/// into the top-right or bottom-right; one slot in six breaks to the
/// bottom-left so a wall of islands does not all lean the same way.
const _accentCentres = <Offset>[
  Offset(0.84, 0.16), // silk — top-right (Terracotta Sky)
  Offset(0.80, 0.84), // eclipse — bottom-right (Midnight Sea)
  Offset(0.82, 0.18), // dunes — top-right
  Offset(0.78, 0.82), // arches — bottom-right (Ivory Rain)
  Offset(0.84, 0.20), // waves — top-right
  Offset(0.18, 0.84), // disc — bottom-left, the odd pour
];

/// Where the tiny red droplet lands, per variant slot — always clear
/// of the centre note, near the accent pool's inner shore.
const _dropletCentres = <Offset>[
  Offset(0.72, 0.62),
  Offset(0.30, 0.78),
  Offset(0.68, 0.32),
  Offset(0.26, 0.66),
  Offset(0.76, 0.56),
  Offset(0.60, 0.80),
];

/// The deterministic island style for a seed (a track id).
class BttArtworkStyle {
  final int paletteIndex;
  final BttArtVariant variant;

  /// Small per-song wobble around the v2 blob radii, derived from the
  /// same hash. Zero (the plain v2 blob) for hand-built styles.
  final int shapeSeed;

  const BttArtworkStyle(this.paletteIndex, this.variant, {this.shapeSeed = 0});

  BttArtPalette get palette => bttArtPalettes[paletteIndex];

  /// Accent pool centre, as a fraction of the island's box.
  Offset get accentCentre => _accentCentres[variant.index];

  /// 0 = single eighth note, 1 = beamed pair, 2 = single with flag.
  int get noteKind => variant.index % 3;

  /// Red droplet centre, as a fraction of the island's box.
  Offset get dropletCentre => _dropletCentres[variant.index];

  factory BttArtworkStyle.forSeed(String? seed) {
    final text = (seed == null || seed.isEmpty) ? 'btmus' : seed;
    var hash = 0x811C9DC5;
    for (final unit in text.codeUnits) {
      hash ^= unit & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
      hash ^= (unit >> 8) & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return BttArtworkStyle(
      hash % bttArtPalettes.length,
      BttArtVariant.values[(hash >> 11) % BttArtVariant.values.length],
      shapeSeed: (hash ^ (hash >> 16)) & 0xFFFF,
    );
  }

  /// Eight radius multipliers (0.90–1.10) wobbling the v2 blob radii
  /// for this song. Deterministic LCG off [shapeSeed]; the top-right
  /// stays the widest corner because the base radii differ by far
  /// more than the wobble.
  List<double> get radiusWobble {
    var state = (shapeSeed * 2654435761) & 0xFFFFFFFF;
    return List<double>.generate(8, (_) {
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      return 0.90 + (state % 1000) / 1000 * 0.20;
    });
  }

  @override
  bool operator ==(Object other) =>
      other is BttArtworkStyle &&
      other.paletteIndex == paletteIndex &&
      other.variant == variant &&
      other.shapeSeed == shapeSeed;

  @override
  int get hashCode => Object.hash(paletteIndex, variant, shapeSeed);
}

/// The v2 island outline for a box of [size]: elliptical corner radii
/// 34% 66% 58% 42% / 44% 38% 62% 56% (TL TR BR BL, x then y), each
/// wobbled by the style's seed. [RRect] applies the same
/// proportional shrink CSS does when adjacent radii overflow a side.
///
/// Islands are square in v2. A strongly non-square box (a legacy wide
/// hero) eases the radii toward a plain rounded rect of [radius], so
/// the liquid fills its card instead of pinching into a lozenge.
Path bttIslandPath(Size size, BttArtworkStyle style, {double radius = 12}) {
  final w = size.width;
  final h = size.height;
  final squareness = (1 - (w - h).abs() / math.max(w, h) * 2.2).clamp(0.0, 1.0);
  final wobble = style.radiusWobble;
  Radius corner(double px, double py, int i) => Radius.elliptical(
        ui.lerpDouble(radius, px * w * wobble[i], squareness)!,
        ui.lerpDouble(radius, py * h * wobble[i + 1], squareness)!,
      );
  return Path()
    ..addRRect(RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: corner(0.34, 0.44, 0),
      topRight: corner(0.66, 0.38, 2),
      bottomRight: corner(0.58, 0.62, 4),
      bottomLeft: corner(0.42, 0.56, 6),
    ));
}

class BttArtwork extends StatelessWidget {
  final String? artworkPath;
  final String? artworkUrl;

  /// Track id: seeds the generated island when no real cover exists,
  /// and the island outline a real cover is clipped to.
  final String? seed;
  final double size;

  /// Non-square islands (a wide hero). Default to [size].
  final double? width;
  final double? height;

  /// Corner radius a strongly non-square box eases toward; a square
  /// island ignores it and takes the full v2 blob.
  final double radius;

  /// Soft drop shadow + dominant-colour glow behind the island,
  /// following the blob outline. Off inside glass cards, where the
  /// card already carries the depth.
  final bool shadow;

  const BttArtwork({
    super.key,
    this.artworkPath,
    this.artworkUrl,
    this.seed,
    this.size = 52,
    this.width,
    this.height,
    this.radius = 12,
    this.shadow = false,
  });

  @override
  Widget build(BuildContext context) {
    // Item 16: low-resources halves the decode cap and drops the
    // blurred shadow. Listening here rebuilds covers on toggle.
    return ValueListenableBuilder<bool>(
      valueListenable: BtResourceMode.low,
      builder: (context, low, _) => _build(context, low: low),
    );
  }

  Widget _build(BuildContext context, {required bool low}) {
    final w = width ?? size;
    final h = height ?? size;
    final style = BttArtworkStyle.forSeed(seed ?? artworkPath ?? artworkUrl);
    // Decode real covers at display size, never full resolution in a
    // list; both dimensions capped (see bttCoverProvider).
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final capPx = ((math.max(w, h) * dpr) / (low ? 2 : 1))
        .round()
        .clamp(32, low ? 600 : 1200);

    Widget generated() => RepaintBoundary(
          child: CustomPaint(
            size: Size(w, h),
            painter: BttArtworkPainter(style, radius: radius),
          ),
        );

    Widget? real;
    if (artworkPath != null && artworkPath!.isNotEmpty) {
      real = Image(
        image: bttCoverProvider(FileImage(File(artworkPath!)), capPx),
        width: w,
        height: h,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => generated(),
      );
    } else if (artworkUrl != null && artworkUrl!.startsWith('http')) {
      real = Image(
        image: bttCoverProvider(NetworkImage(artworkUrl!), capPx),
        width: w,
        height: h,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => generated(),
      );
    }

    // A real cover is shown as-is inside the island outline; only a
    // generated island carries the liquid pour and the centre note.
    final island = real == null
        ? generated()
        : ClipPath(
            clipper: _IslandClipper(style, radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                real,
                // Hairline glass edge over the cover, as on the pour.
                CustomPaint(painter: _IslandEdgePainter(style, radius)),
              ],
            ),
          );

    // Low-resources: no blurred shadow layer (item 16).
    if (!shadow || low) return SizedBox(width: w, height: h, child: island);
    return SizedBox(
      width: w,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _IslandShadowPainter(style, radius),
            ),
          ),
          island,
        ],
      ),
    );
  }
}

class _IslandClipper extends CustomClipper<Path> {
  final BttArtworkStyle style;
  final double radius;
  const _IslandClipper(this.style, this.radius);

  @override
  Path getClip(Size size) => bttIslandPath(size, style, radius: radius);

  @override
  bool shouldReclip(_IslandClipper old) =>
      old.style != style || old.radius != radius;
}

/// The island's soft shadow: the blob outline itself, dropped and
/// blurred, plus a fainter halo of the dominant liquid. Painted
/// behind the island and allowed to overflow its box, like the v2
/// `box-shadow` under a cover.
class _IslandShadowPainter extends CustomPainter {
  final BttArtworkStyle style;
  final double radius;
  const _IslandShadowPainter(this.style, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final path = bttIslandPath(size, style, radius: radius);
    final minDim = math.min(size.width, size.height);
    canvas.drawPath(
      path.shift(Offset(0, minDim * 0.07)),
      Paint()
        ..color = style.palette.mid.withValues(alpha: 0.32)
        ..maskFilter =
            MaskFilter.blur(BlurStyle.normal, (minDim * 0.16).clamp(4, 42)),
    );
    canvas.drawPath(
      path.shift(Offset(0, minDim * 0.10)),
      Paint()
        ..color = const Color(0x8C000000)
        ..maskFilter =
            MaskFilter.blur(BlurStyle.normal, (minDim * 0.11).clamp(3, 30)),
    );
  }

  @override
  bool shouldRepaint(_IslandShadowPainter old) =>
      old.style != style || old.radius != radius;
}

/// Hairline light edge tracing the blob, so the island reads as a
/// liquid surface with a rim, not a flat cut-out.
class _IslandEdgePainter extends CustomPainter {
  final BttArtworkStyle style;
  final double radius;
  const _IslandEdgePainter(this.style, this.radius);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawPath(
      bttIslandPath(size, style, radius: radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.16),
    );
  }

  @override
  bool shouldRepaint(_IslandEdgePainter old) =>
      old.style != style || old.radius != radius;
}

/// The player's room: the song's own liquids in the sea behind it,
/// on the same dark base as the island. The dominant colour glows
/// from the top, the accent pools low and small, the fixed pale
/// liquid breathes faintly at the top, v2 wave bands roll along the
/// bottom, and a dark fall keeps
/// ivory text readable. A real cover is decoded tiny (64 px) and
/// blurred once inside a [RepaintBoundary] under the same fall and
/// waves — never a live full-screen blur of a full-resolution image.
class BttArtworkRoom extends StatelessWidget {
  final String? artworkPath;
  final String? artworkUrl;
  final String? seed;

  const BttArtworkRoom({
    super.key,
    this.artworkPath,
    this.artworkUrl,
    this.seed,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: BtResourceMode.low,
      builder: (context, low, _) => _build(context, low: low),
    );
  }

  Widget _build(BuildContext context, {required bool low}) {
    final palette = BttArtworkStyle.forSeed(seed).palette;

    Widget liquidRoom() => DecoratedBox(
          decoration: const BoxDecoration(color: Color(0xFF0A0A09)),
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.55, -0.95),
                    radius: 1.25,
                    colors: [
                      palette.mid.withValues(alpha: 0.52),
                      palette.deep.withValues(alpha: 0.36),
                      palette.deep.withValues(alpha: 0),
                    ],
                    stops: const [0, 0.45, 1],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.85, -1.0),
                    radius: 0.9,
                    colors: [
                      kBttFixedPaleLiquid.withValues(alpha: 0.14),
                      kBttFixedPaleLiquid.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.95, 0.55),
                    radius: 0.85,
                    colors: [
                      palette.glow.withValues(alpha: 0.30),
                      palette.glow.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

    Widget? cover;
    // Both dimensions capped (tall-cover decode blow-up, items 6/11);
    // low-resources decodes at 32px and skips the blur layer below.
    final roomCap = low ? 32 : 64;
    if (artworkPath != null && artworkPath!.isNotEmpty) {
      cover = Image(
        image: bttCoverProvider(FileImage(File(artworkPath!)), roomCap),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => liquidRoom(),
      );
    } else if (artworkUrl != null && artworkUrl!.startsWith('http')) {
      cover = Image(
        image: bttCoverProvider(NetworkImage(artworkUrl!), roomCap),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => liquidRoom(),
      );
    }

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 4.2 performance: the room behind the player used to wrap the
          // cover in a live 28 px ImageFiltered blur — re-rasterised on
          // every frame while the sheet drags on an A12. The cover is
          // decoded at 64 px and then composited as a low-opacity wash
          // over the liquid gradient: same colour, no per-frame blur cost.
          liquidRoom(),
          if (cover != null)
            Opacity(
              opacity: 0.38,
              // Low-resources: no blur layer at all (item 16); the
              // 32px decode scaled up is already soft.
              child: low
                  ? cover
                  : ImageFiltered(
                      // Small raster only (64 px decode, scaled up) —
                      // static, cached by the RepaintBoundary.
                      imageFilter: ui.ImageFilter.blur(
                          sigmaX: 6, sigmaY: 6, tileMode: TileMode.decal),
                      child: cover,
                    ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  BttColors.bgObsidian.withValues(alpha: 0.18),
                  BttColors.bgObsidian.withValues(alpha: 0.55),
                  BttColors.bgObsidian.withValues(alpha: 0.92),
                ],
                stops: const [0, 0.52, 0.88],
              ),
            ),
          ),
          // The v2 wave bands along the foot of the screen.
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 190,
            child: CustomPaint(painter: _RoomWavesPainter()),
          ),
        ],
      ),
    );
  }
}

/// Three rolling bands — BT blue, terracotta, near-black — the
/// `.waves` SVG from screens.html, as paths.
class _RoomWavesPainter extends CustomPainter {
  const _RoomWavesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    void band(double y, double lift, Color color) {
      final w = size.width;
      final path = Path()
        ..moveTo(-40, y)
        ..quadraticBezierTo(w * 0.18, y - lift, w * 0.38, y - lift * 0.1)
        ..quadraticBezierTo(w * 0.58, y + lift * 0.5, w * 0.78, y - lift * 0.2)
        ..quadraticBezierTo(w * 0.92, y - lift * 0.55, w + 40, y)
        ..lineTo(w + 40, size.height)
        ..lineTo(-40, size.height)
        ..close();
      canvas.drawPath(path, Paint()..color = color);
    }

    band(size.height * 0.52, 42, const Color(0x596D2797));
    band(size.height * 0.70, 36, const Color(0x47C04D36));
    band(size.height * 0.86, 30, const Color(0x8C0A0A09));
  }

  @override
  bool shouldRepaint(_RoomWavesPainter old) => false;
}

/// Paints one generated liquid island: dominant pour, accent pool,
/// sheen, rim, and the tiny white note at the centre.
class BttArtworkPainter extends CustomPainter {
  final BttArtworkStyle style;
  final double radius;

  const BttArtworkPainter(this.style, {this.radius = 12});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = style.palette;
    final rect = Offset.zero & size;
    final minDim = math.min(size.width, size.height);
    final island = bttIslandPath(size, style, radius: radius);

    canvas.save();
    canvas.clipPath(island);

    // The pour, in Ahmed's proportions over a dark base:
    // 52% dominant liquid, 25% fixed pale liquid at low strength,
    // 18% second palette liquid, 5% crimson (#8B192E) droplet. The
    // fields overlap and dissolve into each other, so the weights
    // read as masses of liquid, not as hard-edged shares.

    // Dark base: the deep shade under everything, darkest at the
    // far edge. The island never reads as bright paper.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.48, -0.40),
          radius: 1.30,
          colors: [p.mid, p.deep, const Color(0xFF0A0A09)],
          stops: const [0, 0.62, 1],
        ).createShader(rect),
    );

    // Dominant liquid (~52%): one big soft mass through the left
    // and centre, lit face top-left deepening to the dominant.
    final dominantRect = Rect.fromCircle(
      center: Offset(size.width * 0.36, size.height * 0.44),
      radius: minDim * 0.78,
    );
    canvas.drawOval(
      dominantRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            p.colour,
            p.mid,
            p.mid.withValues(alpha: 0),
          ],
          stops: const [0, 0.58, 1],
        ).createShader(dominantRect),
    );

    // Second palette liquid (~18%): pooled in one corner, a solid
    // core dissolving into the dominant.
    final accent = style.accentCentre;
    final accentCentre =
        Offset(accent.dx * size.width, accent.dy * size.height);
    final accentRect =
        Rect.fromCircle(center: accentCentre, radius: minDim * 0.56);
    canvas.drawOval(
      accentRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            p.glow,
            p.glow.withValues(alpha: 0.9),
            p.glow.withValues(alpha: 0),
          ],
          stops: const [0, 0.32, 1],
        ).createShader(accentRect),
    );

    // Fixed pale liquid (~25%): the same ivory/grey-brown on every
    // island, a wide soft field at low strength over the top-left,
    // lightening the dominant's lit face without ever turning the
    // island into paper.
    final paleRect = Rect.fromCenter(
      center: Offset(size.width * 0.22, size.height * 0.14),
      width: size.width * 0.98,
      height: size.height * 0.80,
    );
    canvas.drawOval(
      paleRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            kBttFixedPaleLiquid.withValues(alpha: 0.36),
            kBttFixedPaleLiquid.withValues(alpha: 0.15),
            kBttFixedPaleLiquid.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(paleRect),
    );

    // Highlight sheen top-left — the v2 `.cover:after` gloss, kept
    // faint now that the pale liquid does the lightening.
    final sheenRect = Rect.fromCenter(
      center: Offset(size.width * 0.28, size.height * 0.18),
      width: size.width * 0.9,
      height: size.height * 0.7,
    );
    canvas.drawOval(
      sheenRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.26),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0, 0.72],
        ).createShader(sheenRect),
    );

    // crimson (#8B192E) (~5%): a liquid current streaming through the
    // island, never a literal drop or badge. Seeded entry height,
    // wavy path, soft edges dissolving into the pour.
    final droplet = style.dropletCentre;
    final streamY = size.height * (0.62 + droplet.dy * 0.22);
    final stream = Path()
      ..moveTo(-size.width * 0.05, streamY)
      ..cubicTo(size.width * 0.30, streamY - minDim * 0.16, size.width * 0.55,
          streamY + minDim * 0.14, size.width * 1.05, streamY - minDim * 0.08);
    canvas.drawPath(
      stream,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = minDim * 0.052
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, minDim * 0.045)
        ..shader = LinearGradient(colors: [
          kBttCrimsonCurrent.withValues(alpha: 0),
          kBttCrimsonCurrent.withValues(alpha: 0.72),
          const Color(0xFFFF6B5E).withValues(alpha: 0.75),
          kBttCrimsonCurrent.withValues(alpha: 0),
        ], stops: const [
          0,
          0.35,
          0.7,
          1
        ]).createShader(rect),
    );

    // The tiny white note, centred. Sized like v2: a third of a
    // thumb, but capped so it stays tiny on the player's island.
    final noteHeight = (minDim * 0.30).clamp(9.0, 36.0);
    final note = _notePath(style.noteKind, noteHeight);
    final noteBounds = note.getBounds();
    final centred = note.shift(Offset(
      size.width / 2 - noteBounds.center.dx,
      size.height / 2 - noteBounds.center.dy,
    ));
    canvas.drawPath(
      centred.shift(Offset(0, noteHeight * 0.045)),
      Paint()
        ..color = const Color(0x47000000)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, noteHeight * 0.055),
    );
    canvas.drawPath(
      centred,
      Paint()..color = Colors.white.withValues(alpha: 0.94),
    );

    canvas.restore();

    // Rim light tracing the blob.
    canvas.drawPath(
      island,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.16),
    );
  }

  /// The centre note as a filled path in a box [height] tall:
  /// kind 0 single eighth, 1 beamed pair, 2 single with a flag.
  /// Painted, never typeset, so it renders identically everywhere.
  Path _notePath(int kind, double height) {
    final h = height;
    Path head(Offset centre, double rx, double ry) {
      final oval = Path()
        ..addOval(
            Rect.fromCenter(center: centre, width: rx * 2, height: ry * 2));
      final m = Matrix4.identity()
        ..translateByDouble(centre.dx, centre.dy, 0, 1)
        ..rotateZ(-0.32)
        ..translateByDouble(-centre.dx, -centre.dy, 0, 1);
      return oval.transform(m.storage);
    }

    final path = Path();
    if (kind == 1) {
      // Beamed pair ♫: two heads, two stems, one slanted beam.
      path
        ..addPath(
            head(Offset(h * 0.24, h * 0.86), h * 0.20, h * 0.145), Offset.zero)
        ..addPath(
            head(Offset(h * 0.78, h * 0.78), h * 0.20, h * 0.145), Offset.zero)
        ..addRect(Rect.fromLTRB(h * 0.40, h * 0.16, h * 0.475, h * 0.86))
        ..addRect(Rect.fromLTRB(h * 0.94, h * 0.08, h * 1.015, h * 0.78))
        ..moveTo(h * 0.40, h * 0.16)
        ..lineTo(h * 1.015, h * 0.08)
        ..lineTo(h * 1.015, h * 0.27)
        ..lineTo(h * 0.40, h * 0.35)
        ..close();
    } else {
      // Single note ♪: head, stem, and a flag curling off the top.
      path
        ..addPath(
            head(Offset(h * 0.30, h * 0.84), h * 0.235, h * 0.165), Offset.zero)
        ..addRect(Rect.fromLTRB(h * 0.485, h * 0.06, h * 0.565, h * 0.84))
        ..moveTo(h * 0.565, h * 0.06)
        ..quadraticBezierTo(h * 0.88, h * 0.16, h * 0.84, h * 0.44)
        ..quadraticBezierTo(h * 0.80, h * 0.28, h * 0.565, h * 0.30)
        ..close();
    }
    return path;
  }

  @override
  bool shouldRepaint(BttArtworkPainter old) =>
      old.style != style || old.radius != radius;
}
