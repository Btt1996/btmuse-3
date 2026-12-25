// BT Flow button tokens — Ahmed, 2026-12-25.
//
// The BT Flow UI Kit v2.1 (bt-rebranding/ui-kit-v2-1) is shape and
// interaction only; colours stay inside the official BT V2 identity,
// never random. The button system Ahmed chose:
//
//   * Primary — the two layers of blue he loves: layer 1 is the deep
//     Dive/Chairs blue family (#022644 deep -> #043860 base), layer 2
//     is the highlight current (#084A78 -> #0E5478) that sweeps up
//     across the surface on press / hover.
//   * Secondary — the beige one paired with it: warm beige
//     (#FAF9F5 ivory -> #E5E1D6 beige) with deep-blue ink.
//   * Crimson (#6D172A -> #8B192E, the alternate-icon red) is visible
//     but never dominant: plus affordance, selected state, the Add
//     action and destructive emphasis only.
//
// Bright colours themselves are fine — Ahmed hates bright
// BACKGROUNDS only, so nothing here is dulled: the beige button is
// meant to glow against the dark sea, and the blue current is meant
// to be seen sweeping.
//
// Day/pale vs dark resolves from the SYSTEM brightness
// (MediaQuery.platformBrightnessOf), integrating with the existing
// theme mechanism instead of inventing a parallel one:
//   * pale: beige primary surface, deep-blue ink, blue layer sweep
//     (ink flips to ivory while the current covers the surface);
//   * dark: deep-blue primary surface, ivory ink, highlight sweep.
// The beige secondary stays beige in both, with deep-blue ink.
//
// Theme variants are preserved: the flow colours live on
// BttThemeTokens (flowBlue*/flowBeige*/flowCrimson*), so Signature
// and Aurora carry the BT identity above while Mono answers in
// neutral charcoal/ivory layers with no hue. BttColors.applyVariant
// records the active variant in [BtFlowPalette.currentVariant].
import 'package:flutter/material.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';

/// Official V2 hexes used by Btmus Flow surfaces. Do not add hues here;
/// new colours belong in the brand-book amendment first.
class BtFlowColors {
  BtFlowColors._();

  static const ivory = Color(0xFFFAF9F5);
  static const deepBlack = Color(0xFF141413);

  // Two-layer blue (Dive #022644/#043860/#084A78, Chairs highlight
  // #0E5478): layer 1 deep -> base, layer 2 current -> bright.
  static const blueDeep = Color(0xFF022644);
  static const blueBase = Color(0xFF043860);
  static const blueCurrent = Color(0xFF084A78);
  static const blueCurrentBright = Color(0xFF0E5478);

  // The beige secondary: ivory -> warm beige -> deeper beige foot.
  static const beige = Color(0xFFE5E1D6);
  static const beigeDeep = Color(0xFFD6CDB6);

  // Btmus Deep-Sea field (dark canvas behind Flow sheets/bars).
  static const deepSeaDeep = Color(0xFF031728);
  static const deepSea = Color(0xFF052138);
  static const deepSeaHighlight = Color(0xFF082A45);

  // Crimson family (MAGO Crimson tokens): the loved red, accent only.
  // The Btmus vein #62101E alone is too dark for a small accent, so the
  // visible accent runs base -> highlight.
  static const crimsonDeep = Color(0xFF47101D);
  static const crimson = Color(0xFF6D172A);
  static const crimsonBright = Color(0xFF8B192E);
  static const vein = Color(0xFF62101E);
}

/// Resolved Flow palette for the current system day/dark setting and
/// the active theme variant.
class BtFlowPalette {
  final Brightness brightness;
  final BttThemeVariant variant;

  /// Sheet / bar background.
  final Color canvas;

  /// Soft control surface (picker rows, text fields, plus button).
  final Color surface;

  /// Primary ink on [canvas] / [surface].
  final Color ink;

  /// Secondary ink.
  final Color inkSoft;

  /// Hairline border.
  final Color border;

  // Two-layer blue, from the variant tokens.
  final Color blueDeep;
  final Color blueBase;
  final Color blueCurrent;
  final Color blueCurrentBright;

  // Beige secondary, from the variant tokens.
  final Color beige;
  final Color beigeDeep;

  // Crimson accent, from the variant tokens.
  final Color crimson;
  final Color crimsonBright;

  const BtFlowPalette._({
    required this.brightness,
    required this.variant,
    required this.canvas,
    required this.surface,
    required this.ink,
    required this.inkSoft,
    required this.border,
    required this.blueDeep,
    required this.blueBase,
    required this.blueCurrent,
    required this.blueCurrentBright,
    required this.beige,
    required this.beigeDeep,
    required this.crimson,
    required this.crimsonBright,
  });

  bool get isDay => brightness == Brightness.light;
  bool get isMono => variant == BttThemeVariant.mono;

  /// The crimson accent: visible, never dominant. Plus / selected /
  /// Add / destructive emphasis only.
  Color get accent => crimsonBright;

  /// Gradient for the one filled crimson action (Add N to playlist).
  LinearGradient get accentGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [crimson, crimsonBright],
      );

  /// Primary rest surface. Dark: layer 1, deep blue -> base blue.
  /// Pale: the beige surface the blue current sweeps across.
  LinearGradient get primaryGradient => isDay
      ? LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [BtFlowColors.ivory, beige],
        )
      : LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [blueDeep, blueBase],
        );

  /// Layer 2: the highlight current that sweeps up on press/hover.
  LinearGradient get primarySweepGradient => LinearGradient(
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
        colors: [blueBase, blueCurrent, blueCurrentBright],
        stops: const [0, 0.55, 1],
      );

  /// Primary ink at rest: deep blue on pale beige, ivory on dark blue.
  Color get primaryInk => isDay ? blueDeep : BtFlowColors.ivory;

  /// Primary ink while pressed: the current covers the surface in
  /// both modes, so the ink is ivory in both.
  Color get primaryPressedInk => BtFlowColors.ivory;

  /// Beige secondary surface, same warm pair in day and dark so the
  /// blue + beige pairing reads identically on either sea.
  LinearGradient get secondaryGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [BtFlowColors.ivory, beige, beigeDeep],
        stops: const [0, 0.62, 1],
      );

  /// Sweep for the beige secondary: a deeper beige current, quieter
  /// than the blue one so primary still leads.
  LinearGradient get secondarySweepGradient => LinearGradient(
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
        colors: [beigeDeep, beige],
      );

  Color get secondaryInk => blueDeep;

  /// Round/icon controls that sit directly on the sea (transport,
  /// header): a translucent deep-blue field with ivory ink in dark;
  /// on pale it is the beige disc with deep-blue ink.
  Color get fieldSurface =>
      isDay ? beige : blueBase.withValues(alpha: 0.55);
  Color get fieldInk => isDay ? blueDeep : BtFlowColors.ivory;
  Color get fieldBorder => isDay
      ? blueDeep.withValues(alpha: 0.22)
      : BtFlowColors.ivory.withValues(alpha: 0.28);

  /// Selected segment / chip: beige on the dark sea, deep blue on
  /// pale — always the opposite pole from its track.
  Color get selectedSurface => isDay ? blueBase : beige;
  Color get selectedInk => isDay ? BtFlowColors.ivory : blueDeep;

  /// Segmented track behind the selected segment.
  Color get segmentTrack =>
      isDay ? beige.withValues(alpha: 0.65) : blueDeep.withValues(alpha: 0.72);
  Color get segmentInk =>
      isDay ? blueDeep : BtFlowColors.ivory.withValues(alpha: 0.82);

  /// Toggle track when on: the blue current. Off: quiet field.
  Color get toggleOnTrack => blueCurrent;
  Color get toggleOffTrack => isDay
      ? beigeDeep.withValues(alpha: 0.8)
      : BtFlowColors.ivory.withValues(alpha: 0.22);
  Color get toggleThumb => BtFlowColors.ivory;

  /// The variant BttColors.applyVariant last applied. Flow surfaces
  /// read it so a variant switch re-skins buttons with everything
  /// else, without a second provider.
  static BttThemeVariant currentVariant = BttThemeVariant.signature;

  static BtFlowPalette of(BuildContext context, {BttThemeVariant? variant}) {
    return resolve(
      // Item 18: follow the CHOSEN brightness (dark/light/system
      // already resolved into the MaterialApp theme), not the raw
      // platform brightness — a light choice on a dark phone must
      // still get day buttons.
      brightness: Theme.of(context).brightness,
      variant: variant ?? currentVariant,
    );
  }

  static BtFlowPalette resolve({
    required Brightness brightness,
    BttThemeVariant variant = BttThemeVariant.signature,
    BttThemeTokens? tokenOverride,
  }) {
    final tokens = tokenOverride ?? tokensFor(variant);
    final day = brightness == Brightness.light;
    final mono = variant == BttThemeVariant.mono;
    return BtFlowPalette._(
      brightness: brightness,
      variant: variant,
      // Day system: ivory canvas. Dark system: Btmus Deep-Sea field
      // (neutral charcoal under Mono, which carries no hue).
      canvas: day
          ? BtFlowColors.ivory
          : (mono ? const Color(0xFF1E1E1E) : BtFlowColors.deepSea),
      // Warm ivory-beige soft surface by day — never plain white.
      surface: day
          ? const Color(0xFFF3EFE3)
          : (mono
              ? const Color(0xFF262626)
              : BtFlowColors.deepSeaHighlight),
      ink: day ? tokens.flowBlueDeep : BtFlowColors.ivory,
      inkSoft:
          day ? const Color(0xFF3D5A6E) : const Color(0xFFC9D4D8),
      border: day
          ? tokens.flowBlueDeep.withValues(alpha: 0.12)
          : BtFlowColors.ivory.withValues(alpha: 0.18),
      blueDeep: tokens.flowBlueDeep,
      blueBase: tokens.flowBlueBase,
      blueCurrent: tokens.flowBlueCurrent,
      blueCurrentBright: tokens.flowBlueCurrentBright,
      beige: tokens.flowBeige,
      beigeDeep: tokens.flowBeigeDeep,
      crimson: tokens.flowCrimson,
      crimsonBright: tokens.flowCrimsonBright,
    );
  }

  /// Signature day / dark, for callers that need a fixed palette.
  static BtFlowPalette get day => resolve(brightness: Brightness.light);
  static BtFlowPalette get dark => resolve(brightness: Brightness.dark);
}
