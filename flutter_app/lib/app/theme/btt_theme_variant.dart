import 'package:flutter/material.dart';

/// Theme variants (v3.0.5, item 12).
///
/// A variant is a palette AND a layout: each one carries its own surface
/// colors, accent gradient, corner radius, and list density, so switching
/// themes changes the format of the design, not just its colors.
///
/// * [BttThemeVariant.signature] — BT Sea (3.2, Ahmed's chosen
///   direction): obsidian and plum, burgundy silk, champagne gold,
///   ivory serif display, 22 px cards, standard density. The BT
///   violet → magenta → pink-red gradient is reserved for the monogram
///   and the active-tab thread. The enum value and persisted id stay
///   `signature`, so a stored 3.1 preference lands here, not on a reset.
/// * [BttThemeVariant.mono] — black & white: true-black surfaces, a
///   white/silver accent (no hue), squarer 10 px cards, compact density.
/// * [BttThemeVariant.aurora] — warm dark: deep plum-brown surfaces with
///   an amber → rose gradient, rounder 26 px cards, comfortable density.
///
/// The tokens are plain `const` data. [BttColors.applyVariant] copies
/// them into the mutable statics the 400+ existing call sites read, and
/// [BttTheme.buildDarkTheme] takes the same tokens for the ThemeData
/// slots (card shape, chips, list density, inputs) — so a variant changes
/// both the palette and the layout in one place.
enum BttThemeVariant {
  signature,
  mono,
  aurora;

  String get id => name;

  String get displayName => switch (this) {
        BttThemeVariant.signature => 'BT Sea',
        BttThemeVariant.mono => 'Mono',
        BttThemeVariant.aurora => 'Aurora',
      };

  String get description => switch (this) {
        BttThemeVariant.signature =>
          'Official BT identity: living pale sea in deep dark, Instrument Serif/Inter, Sharbon.',
        BttThemeVariant.mono =>
          'Black & white. No hue, squarer cards, tighter lists — minimal and flat.',
        BttThemeVariant.aurora =>
          'Warm plum dark with an amber → rose gradient, rounder cards, roomier lists.',
      };

  static BttThemeVariant fromId(String? id) {
    for (final v in BttThemeVariant.values) {
      if (v.id == id) return v;
    }
    return BttThemeVariant.signature;
  }
}

class BttThemeTokens {
  final BttThemeVariant variant;

  final Color bgObsidian;
  final Color bgElevated;
  final Color bgCard;
  final Color bgCardHighlight;
  final Color borderSubtle;
  final Color borderStrong;

  final Color accentViolet;
  final Color accentMagenta;
  final Color accentPink;
  final LinearGradient accentGradient;

  final Color glassSurface;

  /// BT Sea materials (3.2). In Signature these are the champagne
  /// golds, burgundy silk and plum of the approved mockups; Mono maps
  /// them to silver/grey and Aurora to amber/rose, so screens can ask
  /// for "the jewel" and every variant still answers in its own voice.
  final Color gold;
  final Color goldDeep;
  final Color goldBright;
  final Color silk;
  final Color plum;

  final Color success;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color danger;
  final Color warning;

  /// BT Flow button colours (Ahmed, 2026-12-25): the two layers of
  /// blue (deep -> base, current -> bright sweep), the beige
  /// secondary, and the crimson accent. Defaults are the official
  /// V2 identity, so Signature and Aurora carry it unchanged and an
  /// imported redesign that knows nothing of Flow still gets the
  /// identity buttons; Mono overrides them with neutral charcoal /
  /// ivory layers, because Mono carries no hue. Resolution into
  /// day/dark button surfaces lives in bt_flow_tokens.dart.
  final Color flowBlueDeep;
  final Color flowBlueBase;
  final Color flowBlueCurrent;
  final Color flowBlueCurrentBright;
  final Color flowBeige;
  final Color flowBeigeDeep;
  final Color flowCrimson;
  final Color flowCrimsonBright;

  /// Corner radius for cards, inputs and sheets in this variant.
  final double cardRadius;

  /// List-tile density: Mono is compact, Signature standard,
  /// Aurora comfortable.
  final VisualDensity listDensity;

  const BttThemeTokens({
    required this.variant,
    required this.bgObsidian,
    required this.bgElevated,
    required this.bgCard,
    required this.bgCardHighlight,
    required this.borderSubtle,
    required this.borderStrong,
    required this.accentViolet,
    required this.accentMagenta,
    required this.accentPink,
    required this.accentGradient,
    required this.glassSurface,
    required this.gold,
    required this.goldDeep,
    required this.goldBright,
    required this.silk,
    required this.plum,
    required this.success,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.danger,
    required this.warning,
    this.flowBlueDeep = const Color(0xFF022644),
    this.flowBlueBase = const Color(0xFF043860),
    this.flowBlueCurrent = const Color(0xFF084A78),
    this.flowBlueCurrentBright = const Color(0xFF0E5478),
    this.flowBeige = const Color(0xFFE5E1D6),
    this.flowBeigeDeep = const Color(0xFFD6CDB6),
    this.flowCrimson = const Color(0xFF6D172A),
    this.flowCrimsonBright = const Color(0xFF8B192E),
    required this.cardRadius,
    required this.listDensity,
  });
}

/// Signature — BT Sea (3.2). Palette from the approved mockups:
/// obsidian `#07050C`, plum `#17101F`/`#24102E`, burgundy silk
/// `#5B1A4E` → `#B92B57`, champagne `#E8C98A`/`#C69A58`/`#F0D69E`,
/// ivory `#F4EEE5`, muted lilac-grey `#A99DB0`. Borders are gold-tinted,
/// never grey. Legacy token names keep working for the screens that
/// read them: [BttThemeTokens.accentPink] is now the champagne gold
/// (the one jewel), [BttThemeTokens.accentMagenta] the burgundy-rose,
/// [BttThemeTokens.accentViolet] the violet of the BT thread — while
/// [BttThemeTokens.accentGradient] stays the unchanged BT monogram
/// gradient, jewelry only.
const BttThemeTokens signatureTokens = BttThemeTokens(
  variant: BttThemeVariant.signature,
  // Btmus 4.0 BT Sea: deep dark base, pale BT Blue + Terracotta liquids,
  // ivory text opposite the dark sea. Legacy token names kept for call
  // sites: gold = ivory jewel, silk = deep blue, plum = deep terracotta.
  bgObsidian: Color(0xFF0A0A09),
  bgElevated: Color(0xFF10181C),
  bgCard: Color(0xFF141E24),
  bgCardHighlight: Color(0xFF1C2A30),
  borderSubtle: Color(0x1FFFFFFF),
  borderStrong: Color(0x38FFFFFF),
  accentViolet: Color(0xFF57B6D9),
  accentMagenta: Color(0xFFE0704F),
  accentPink: Color(0xFF7FD0EE),
  accentGradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1282AF), Color(0xFF57B6D9), Color(0xFFE0704F)],
  ),
  glassSurface: Color(0x14FFFFFF),
  gold: Color(0xFFFAF9F5),
  goldDeep: Color(0xFF9E9688),
  goldBright: Color(0xFFFFFFFF),
  silk: Color(0xFF06384D),
  plum: Color(0xFF4A1E14),
  success: Color(0xFF34D399),
  textPrimary: Color(0xFFFAF9F5),
  textSecondary: Color(0xFFC9D4D8),
  textMuted: Color(0xFF9E9688),
  danger: Color(0xFFEF4444),
  warning: Color(0xFFF59E0B),
  cardRadius: 24,
  listDensity: VisualDensity.standard,
);

/// Mono — black & white. Accents are white/silver; the "gradient" is a
/// white → light-gray ramp, so gradient surfaces read as solid light.
const BttThemeTokens monoTokens = BttThemeTokens(
  variant: BttThemeVariant.mono,
  bgObsidian: Color(0xFF000000),
  bgElevated: Color(0xFF0A0A0A),
  bgCard: Color(0xFF141414),
  bgCardHighlight: Color(0xFF1E1E1E),
  borderSubtle: Color(0x1FFFFFFF),
  borderStrong: Color(0x33FFFFFF),
  accentViolet: Color(0xFFE5E5E5),
  accentMagenta: Color(0xFFD4D4D4),
  accentPink: Color(0xFFFFFFFF),
  accentGradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFFFFF), Color(0xFFE5E5E5), Color(0xFFD4D4D4)],
  ),
  glassSurface: Color(0x0FFFFFFF),
  gold: Color(0xFFE5E5E5),
  goldDeep: Color(0xFFA3A3A3),
  goldBright: Color(0xFFFFFFFF),
  silk: Color(0xFF262626),
  plum: Color(0xFF1E1E1E),
  success: Color(0xFF34D399),
  textPrimary: Color(0xFFF5F5F5),
  textSecondary: Color(0xFFA3A3A3),
  textMuted: Color(0xFF737373),
  danger: Color(0xFFEF4444),
  warning: Color(0xFFF59E0B),
  // Flow buttons in Mono: two neutral layers, ivory secondary, and a
  // charcoal accent — the same choreography, no hue.
  flowBlueDeep: Color(0xFF141413),
  flowBlueBase: Color(0xFF262626),
  flowBlueCurrent: Color(0xFF404040),
  flowBlueCurrentBright: Color(0xFF595959),
  flowBeige: Color(0xFFE5E5E5),
  flowBeigeDeep: Color(0xFFD4D4D4),
  flowCrimson: Color(0xFF262626),
  flowCrimsonBright: Color(0xFF404040),
  cardRadius: 10,
  listDensity: VisualDensity.compact,
);

/// Aurora — warm plum dark, amber → rose accent, rounder cards.
const BttThemeTokens auroraTokens = BttThemeTokens(
  variant: BttThemeVariant.aurora,
  bgObsidian: Color(0xFF14090B),
  bgElevated: Color(0xFF1E0F14),
  bgCard: Color(0xFF2A1620),
  bgCardHighlight: Color(0xFF35202A),
  borderSubtle: Color(0x1FFFFFFF),
  borderStrong: Color(0x33FFFFFF),
  accentViolet: Color(0xFFF59E0B),
  accentMagenta: Color(0xFFF43F5E),
  accentPink: Color(0xFFFB923C),
  accentGradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF59E0B), Color(0xFFF43F5E), Color(0xFFFB923C)],
  ),
  glassSurface: Color(0x0FFFFFFF),
  gold: Color(0xFFFBBF24),
  goldDeep: Color(0xFFF59E0B),
  goldBright: Color(0xFFFDE68A),
  silk: Color(0xFF5B1A2E),
  plum: Color(0xFF35202A),
  success: Color(0xFF34D399),
  textPrimary: Color(0xFFFFF7ED),
  textSecondary: Color(0xFFD6A99A),
  textMuted: Color(0xFF9C7A72),
  danger: Color(0xFFEF4444),
  warning: Color(0xFFFBBF24),
  cardRadius: 26,
  listDensity: VisualDensity.comfortable,
);

BttThemeTokens tokensFor(BttThemeVariant variant) => switch (variant) {
      BttThemeVariant.signature => signatureTokens,
      BttThemeVariant.mono => monoTokens,
      BttThemeVariant.aurora => auroraTokens,
    };
