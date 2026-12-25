// ─── Btmus 3.0.5 theme tokens ─────────────────────────────────────────────
// Phase 2, Stream C — typography / spacing normalization.
// Redesign (2026-11-22): BT monogram brand — violet → magenta → pink-red
// gradient sampled from the new logo. The old cyan / gold / green brand
// accents are retired; green survives only as the functional `success`
// color (downloaded / synced / complete states), never as brand.
//
// THEMES (v3.0.5, item 12): the palette is no longer `const` —
// [BttColors.applyVariant] swaps these statics at runtime when the user
// picks Signature / Mono / Aurora in Settings, and every call site reads
// the current values on its next build. Do NOT re-add `const` to a
// `BttColors` reference: `const` widgets that used them had their `const`
// removed in the v3.0.5 pass (the analyzer enforces this). The token sets
// live in `btt_theme_variant.dart`; `signatureTokens` holds the values
// below, so the default look is unchanged.
//
// FONTS (3.2 BT Sea):
//   Body    — Plus Jakarta Sans (GoogleFonts.plusJakartaSansTextTheme)
//   Display — Playfair Display, w600 (serif display + app-bar titles;
//             headlineSmall carries the gold-italic variant)
//   Labels  — JetBrains Mono, w500 (labelSmall)
//   GoogleFonts appears ONLY in this file.
//   WHY google_fonts and not bundled files: binary font files cannot go
//   through the plain-text GitHub push this project ships by, and
//   google_fonts is already a dependency carrying the body/mono fonts.
//   OFFLINE CAVEAT, stated plainly: google_fonts downloads a family on
//   first use and caches it on the phone. A first launch with no network
//   renders display text in the system serif fallback (Georgia / serif)
//   instead of Playfair until a launch with network caches it; the app
//   never blocks on it. Bundling subset font files remains the right
//   fix if a binary-capable push path ever exists.
//
// TYPE SCALE (3.2): display serif 38/30/24, section serif 20, titles
//   16/15, body 13.5, captions 11.5. Letterspaced uppercase eyebrows
//   (~10 px, see bt_sea_widgets.dart) are the engraving. Ivory text only for
//   large display and labels on dark; body stays ivory/lilac.
//
// SPACING SCALE — the only spacing values used in the app:
//   4 / 8 / 12 / 16 / 24 / 32  (see BttSpacing below).
//   Theme-level values in this file use BttSpacing constants. Corner radii
//   (card 18, input 14, snackbar 12) are NOT spacing and are unchanged.
//   Spacing inside full_screen_player.dart / mini_player.dart is owned by
//   another stream and is not touched here.
// ──────────────────────────────────────────────────────────────────────────
import 'package:btmu/app/theme/font_scope.dart';
import 'package:flutter/material.dart';
import 'package:btmu/app/theme/bt_flow_tokens.dart';
import 'package:btmu/app/theme/btt_theme_variant.dart';

class BttColors {
  // Mutable theme statics (v3.0.5, item 12). Defaults are the Signature
  // tokens; [applyVariant] swaps them all at once. Call sites read these
  // on every build, so a theme change takes effect on the next rebuild
  // without touching any screen.
  static Color bgObsidian = signatureTokens.bgObsidian;
  static Color bgElevated = signatureTokens.bgElevated;
  static Color bgCard = signatureTokens.bgCard;
  static Color bgCardHighlight = signatureTokens.bgCardHighlight;
  static Color borderSubtle = signatureTokens.borderSubtle;
  static Color borderStrong = signatureTokens.borderStrong;

  // BT monogram brand — gradient sampled from the new logo pixels:
  // violet #6202E1 → magenta #C4009B → pink-red #F70E42.
  // accentPink is the primary accent; accentViolet the secondary;
  // accentMagenta the warm highlight. Use accentGradient wherever the
  // widget supports a gradient (progress bars, play buttons, primary
  // surfaces); otherwise use the single accent that fits the context.
  static Color accentViolet = signatureTokens.accentViolet;
  static Color accentMagenta = signatureTokens.accentMagenta;
  static Color accentPink = signatureTokens.accentPink;
  static LinearGradient accentGradient = signatureTokens.accentGradient;

  // Glass surface: warm tint over the plum ground.
  static Color glassSurface = signatureTokens.glassSurface;

  // BT Sea materials (3.2): champagne golds, burgundy silk, plum.
  // Mono answers in silver, Aurora in amber — see the tokens.
  static Color gold = signatureTokens.gold;
  static Color goldDeep = signatureTokens.goldDeep;
  static Color goldBright = signatureTokens.goldBright;
  static Color silk = signatureTokens.silk;
  static Color plum = signatureTokens.plum;

  // Functional state colors — not brand. `success` keeps the old green
  // value for downloaded / synced / complete states only.
  static Color success = signatureTokens.success;

  static Color textPrimary = signatureTokens.textPrimary;
  static Color textSecondary = signatureTokens.textSecondary;
  static Color textMuted = signatureTokens.textMuted;

  static Color danger = signatureTokens.danger;
  static Color warning = signatureTokens.warning;

  /// The variant currently applied. [tokens] is its token set.
  static BttThemeVariant currentVariant = BttThemeVariant.signature;

  /// Ahmed item 18 (2026-12-25): dark / light / system from the
  /// top-right sun/moon control. [brightness] is the EFFECTIVE
  /// brightness after resolving 'system'; the statics below and
  /// [tokens] already carry the matching palette, so screens reading
  /// them need no brightness branch of their own.
  static Brightness brightness = Brightness.dark;

  static bool get isLight => brightness == Brightness.light;

  static BttThemeTokens get tokens {
    final base = _uiOverride ?? tokensFor(currentVariant);
    return isLight ? lightTokensFor(base) : base;
  }

  /// The real light palette (item 18): pale BT sea, never bright
  /// white/paper (Ahmed hates paper backgrounds). Surfaces are warm
  /// ivory/beige over the pale sea, ink is deep-sea blue, accents
  /// deepen to the V2 flow blues/crimson so they keep contrast.
  /// Mono stays hue-less. Variant layout (radius/density) and the
  /// Flow button colours carry over unchanged.
  static BttThemeTokens lightTokensFor(BttThemeTokens t) {
    final mono = t.variant == BttThemeVariant.mono;
    return BttThemeTokens(
      variant: t.variant,
      bgObsidian: const Color(0xFF84A7C0), // SeaRecipe.paleBase
      bgElevated: const Color(0xFFEDE6D6),
      bgCard: const Color(0xE6FAF9F5),
      bgCardHighlight: const Color(0xFFF3EDDD),
      borderSubtle: const Color(0x26052138),
      borderStrong: const Color(0x47052138),
      accentViolet: mono ? const Color(0xFF404040) : t.flowBlueCurrent,
      accentMagenta: mono ? const Color(0xFF595959) : t.flowCrimsonBright,
      accentPink: mono ? const Color(0xFF141413) : t.flowBlueBase,
      accentGradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: mono
            ? const [Color(0xFF141413), Color(0xFF404040), Color(0xFF595959)]
            : [t.flowBlueBase, t.flowBlueCurrentBright, t.flowCrimsonBright],
      ),
      glassSurface: const Color(0x33FFFFFF),
      gold: mono ? const Color(0xFF141413) : t.flowBlueBase,
      goldDeep: const Color(0xFF5C5546),
      goldBright: mono ? const Color(0xFF000000) : t.flowBlueDeep,
      silk: const Color(0xFFB9CFDC),
      plum: const Color(0xFFDCC7B4),
      success: const Color(0xFF0E7A52),
      textPrimary: const Color(0xFF052138),
      textSecondary: const Color(0xFF144862),
      textMuted: const Color(0xFF47616F),
      danger: const Color(0xFFB4232E),
      warning: const Color(0xFF9A6206),
      flowBlueDeep: t.flowBlueDeep,
      flowBlueBase: t.flowBlueBase,
      flowBlueCurrent: t.flowBlueCurrent,
      flowBlueCurrentBright: t.flowBlueCurrentBright,
      flowBeige: t.flowBeige,
      flowBeigeDeep: t.flowBeigeDeep,
      flowCrimson: t.flowCrimson,
      flowCrimsonBright: t.flowCrimsonBright,
      cardRadius: t.cardRadius,
      listDensity: t.listDensity,
    );
  }

  /// 4.2 (item 4): a full UI redesign imported through Import settings
  /// supplies its own complete token set (palette + radius + density).
  /// When set it wins over the variant tokens, and [applyVariant] still
  /// updates the statics so code reading them sees the redesign.
  static BttThemeTokens? _uiOverride;

  static bool get hasUiOverride => _uiOverride != null;

  /// Installs a full redesign token set and applies it immediately.
  static void applyUiOverride(BttThemeTokens tokens) {
    _uiOverride = tokens;
    applyVariant(currentVariant);
  }

  /// Removes the redesign override (disable / remove / safe mode).
  static void clearUiOverride() {
    if (_uiOverride == null) return;
    _uiOverride = null;
    applyVariant(currentVariant);
  }

  static void _applyTokens(BttThemeTokens t) {
    bgObsidian = t.bgObsidian;
    bgElevated = t.bgElevated;
    bgCard = t.bgCard;
    bgCardHighlight = t.bgCardHighlight;
    borderSubtle = t.borderSubtle;
    borderStrong = t.borderStrong;
    accentViolet = t.accentViolet;
    accentMagenta = t.accentMagenta;
    accentPink = t.accentPink;
    accentGradient = t.accentGradient;
    glassSurface = t.glassSurface;
    gold = t.gold;
    goldDeep = t.goldDeep;
    goldBright = t.goldBright;
    silk = t.silk;
    plum = t.plum;
    success = t.success;
    textPrimary = t.textPrimary;
    textSecondary = t.textSecondary;
    textMuted = t.textMuted;
    danger = t.danger;
    warning = t.warning;
  }

  /// Swaps the whole palette to [variant] (or to the imported UI
  /// redesign when one is installed). Idempotent and cheap; call it
  /// before the first build and on every theme change, then rebuild the
  /// app (the MaterialApp watches the theme provider).
  static void applyVariant(
    BttThemeVariant variant, {
    Brightness brightness = Brightness.dark,
  }) {
    currentVariant = variant;
    BttColors.brightness = brightness;
    // Flow buttons resolve their colours from the active variant
    // (bt_flow_tokens.dart), so they re-skin with everything else.
    BtFlowPalette.currentVariant = variant;
    _applyTokens(tokens);
  }

  /// Card depth: black 40%, blur 24, offset (0, 8). Apply to featured /
  /// playing cards and elevated surfaces; keep flat cards border-only.
  /// Theme-independent, so it stays const.
  static const List<BoxShadow> cardShadow = [
    BoxShadow(
      color: Color(0x7307030E),
      blurRadius: 28,
      offset: Offset(0, 12),
    ),
  ];
}

/// Spacing scale for Btmus 2.00 (Phase 2, Stream C).
///
/// The only spacing values in the app: 4 / 8 / 12 / 16 / 24 / 32.
/// Theme-level spacing in this file uses these constants; screen-level
/// spacing is normalized to the same scale by the owning streams.
class BttSpacing {
  static const double s4 = 4;
  static const double s8 = 8;
  static const double s12 = 12;
  static const double s16 = 16;
  static const double s24 = 24;
  static const double s32 = 32;
}

class BttTheme {
  /// Builds the dark theme for [variant] (default Signature).
  ///
  /// Layout changes per variant (v3.0.5, item 12) — not just colors:
  /// card/input corner radius comes from the tokens, list-tile density
  /// follows the variant, and chips get the variant's radius + selected
  /// color. Screens that hard-code their own radii keep them; the theme
  /// slots below are what change format app-wide.
  ///
  /// [customFontFamily] is the family name of a user-imported font
  /// (item 9), already loaded via FontLoader before the app starts.
  /// When set, body + display text use it instead of Plus Jakarta Sans /
  /// Playfair Display; the small JetBrains Mono labels stay Mono by design.
  static ThemeData buildDarkTheme({
    BttThemeVariant variant = BttThemeVariant.signature,
    String? customFontFamily,
  }) =>
      buildTheme(
        variant: variant,
        customFontFamily: customFontFamily,
        brightness: Brightness.dark,
      );

  /// Item 18: the same theme in the effective [brightness]. Light is
  /// the pale-sea palette ([BttColors.lightTokensFor]), not an
  /// inverted afterthought; callers must also pass the same
  /// brightness to [BttColors.applyVariant] so the statics match.
  static ThemeData buildTheme({
    BttThemeVariant variant = BttThemeVariant.signature,
    String? customFontFamily,
    Brightness brightness = Brightness.dark,
  }) {
    final scope = FontScope.current;
    if (customFontFamily == null || scope == FontScope.whole) {
      return _buildScoped(
          variant: variant,
          customFontFamily: customFontFamily,
          brightness: brightness);
    }
    final theme = _buildScoped(variant: variant, brightness: brightness);
    final t = theme.textTheme;
    TextStyle? f(TextStyle? style) =>
        style?.copyWith(fontFamily: customFontFamily);
    return theme.copyWith(
      textTheme: scope == FontScope.big
          ? t.copyWith(
              displayLarge: f(t.displayLarge),
              displayMedium: f(t.displayMedium),
              displaySmall: f(t.displaySmall),
              headlineLarge: f(t.headlineLarge),
              headlineMedium: f(t.headlineMedium),
              headlineSmall: f(t.headlineSmall),
              titleLarge: f(t.titleLarge),
              titleMedium: f(t.titleMedium),
            )
          : t.copyWith(
              titleSmall: f(t.titleSmall),
              labelLarge: f(t.labelLarge),
              labelMedium: f(t.labelMedium),
              labelSmall: f(t.labelSmall),
            ),
    );
  }

  static ThemeData _buildScoped({
    required BttThemeVariant variant,
    String? customFontFamily,
    Brightness brightness = Brightness.dark,
  }) {
    final base =
        (brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light())
            .textTheme;
    return buildDarkThemeFromTextThemes(
      variant: variant,
      brightness: brightness,
      bodyTextTheme: base.apply(
        fontFamily: customFontFamily ?? 'Inter',
        fontFamilyFallback: const [
          'CupertinoSystemText',
          'Roboto',
          'sans-serif'
        ],
      ),
      displayStyle: customFontFamily != null
          ? TextStyle(
              fontFamily: customFontFamily,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            )
          : const TextStyle(
              // Big titles: Instrument Serif, regular only (no fake bold).
              fontFamily: 'InstrumentSerif',
              fontFamilyFallback: ['Georgia', 'serif'],
              fontWeight: FontWeight.w400,
              letterSpacing: -0.2,
            ),
      // 4.2 (brief): Instrument Serif big titles. The italic style is
      // kept as the display face itself (upright, weight 700) so callers
      // that ask for headlineSmall get the same brand face, never a
      // synthetic italic.
      displayItalicStyle: customFontFamily != null
          ? TextStyle(
              fontFamily: customFontFamily,
              fontWeight: FontWeight.w700,
            )
          : const TextStyle(
              fontFamily: 'InstrumentSerif',
              fontFamilyFallback: ['Georgia', 'serif'],
              fontWeight: FontWeight.w400,
            ),
      monoTextTheme: base.apply(fontFamily: 'Inter'),
      customFontFamily: customFontFamily,
    );
  }

  /// Pure ThemeData mapping, testable without GoogleFonts: the caller
  /// supplies the three text themes (production passes the Google fonts,
  /// tests pass plain `ThemeData.dark().textTheme`). The custom font, when
  /// given, is applied to body + display only — the mono labels are
  /// always the [monoTextTheme] labels, untouched.
  static ThemeData buildDarkThemeFromTextThemes({
    BttThemeVariant variant = BttThemeVariant.signature,
    required TextTheme bodyTextTheme,
    required TextStyle displayStyle,
    TextStyle? displayItalicStyle,
    required TextTheme monoTextTheme,
    String? customFontFamily,
    Brightness brightness = Brightness.dark,
  }) {
    final rawTokens = BttColors._uiOverride ?? tokensFor(variant);
    final tokens = brightness == Brightness.light
        ? BttColors.lightTokensFor(rawTokens)
        : rawTokens;
    final light = brightness == Brightness.light;
    // BT Flow button system (Ahmed, 2026-12-25): two-layer blue
    // primary, beige secondary, crimson accent only. The Material
    // button themes below carry it to every screen that still uses
    // stock buttons; the Flow widgets in bt_flow_controls.dart add
    // the sweep/morph choreography and resolve day/dark from the
    // system brightness themselves. This ThemeData is the dark-sea
    // theme, so its stock buttons take the dark resolution.
    final flow = BtFlowPalette.resolve(
      brightness: brightness,
      variant: variant,
      tokenOverride: tokens,
    );
    const flowPillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.only(
        topLeft: Radius.circular(26),
        topRight: Radius.circular(26),
        bottomRight: Radius.circular(26),
        bottomLeft: Radius.circular(14),
      ),
    );
    const flowButtonText = TextStyle(
      fontFamily: 'Inter',
      fontSize: 14.5,
      fontWeight: FontWeight.w700,
    );
    final baseText = bodyTextTheme;
    final monoLabel = monoTextTheme.labelSmall?.copyWith(
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: Colors.transparent, // living sea behind shell
      colorScheme: (light ? ColorScheme.light : ColorScheme.dark)(
        primary: tokens.accentPink,
        secondary: tokens.accentViolet,
        tertiary: tokens.accentMagenta,
        surface: tokens.bgElevated,
        error: tokens.danger,
        onPrimary: light ? BtFlowColors.ivory : tokens.bgObsidian,
        onSecondary: light ? BtFlowColors.ivory : tokens.bgObsidian,
        onSurface: tokens.textPrimary,
      ),
      textTheme: baseText.copyWith(
        displayLarge: displayStyle.copyWith(
            fontSize: 44, height: 1.05, color: tokens.textPrimary),
        displayMedium: displayStyle.copyWith(
            fontSize: 36, height: 1.08, color: tokens.textPrimary),
        headlineMedium:
            displayStyle.copyWith(fontSize: 28, color: tokens.textPrimary),
        // The brand display face (4.2: no italics — brief). Callers set
        // size/colour; the face itself is Instrument Serif.
        headlineSmall: (displayItalicStyle ?? displayStyle)
            .copyWith(fontSize: 28, color: tokens.gold),
        titleLarge:
            displayStyle.copyWith(fontSize: 24, color: tokens.textPrimary),
        titleMedium: baseText.titleMedium?.copyWith(
          color: tokens.textPrimary,
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
        bodyLarge: baseText.bodyLarge?.copyWith(
          color: tokens.textPrimary,
          fontSize: 15,
        ),
        bodyMedium: baseText.bodyMedium?.copyWith(
          color: tokens.textSecondary,
          fontSize: 13.5,
        ),
        labelSmall: monoLabel?.copyWith(color: tokens.textMuted),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle:
            displayStyle.copyWith(fontSize: 22, color: tokens.textPrimary),
      ),
      cardTheme: CardThemeData(
        color: tokens.bgCard,
        elevation: 0,
        shadowColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
          side: BorderSide(color: tokens.borderSubtle, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.bgElevated,
        hintStyle: TextStyle(color: tokens.textMuted),
        contentPadding: const EdgeInsets.symmetric(
            horizontal: BttSpacing.s16, vertical: BttSpacing.s16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius * 0.75),
          borderSide: BorderSide(color: tokens.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius * 0.75),
          borderSide: BorderSide(color: tokens.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius * 0.75),
          borderSide: BorderSide(color: tokens.goldDeep, width: 1.5),
        ),
      ),
      sliderTheme: SliderThemeData(
        // SliderThemeData has no gradient-track slot: the solid primary
        // accent is used here. Custom progress bars (fullscreen player,
        // mini-player) paint BttColors.accentGradient themselves.
        activeTrackColor: tokens.accentPink,
        inactiveTrackColor: tokens.borderStrong,
        thumbColor: BtFlowColors.ivory,
        overlayColor: tokens.accentPink.withValues(alpha: 0.18),
        trackHeight: BttSpacing.s4,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tokens.bgCardHighlight,
        contentTextStyle: TextStyle(color: tokens.textPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        behavior: SnackBarBehavior.floating,
      ),
      // Variant layout slots: chips (the segment/filter rows on Library,
      // Import) and list tiles follow the variant's radius and
      // density, so a theme changes the format of lists, not just color.
      chipTheme: ChipThemeData(
        backgroundColor: tokens.bgCard,
        // Flow selected chip: the beige pole with deep-blue ink.
        selectedColor: flow.beige,
        disabledColor: tokens.bgCard,
        checkmarkColor: flow.blueDeep,
        labelStyle: TextStyle(color: tokens.textSecondary, fontSize: 12.5),
        secondaryLabelStyle: TextStyle(
            color: flow.blueDeep, fontSize: 12.5, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius * 0.75),
          side: BorderSide(color: tokens.borderSubtle),
        ),
      ),
      // Stock buttons in the Flow system: filled = two-layer blue
      // (base at rest, current as the press overlay), outlined/text
      // = the beige pair. Crimson stays out of stock buttons — it is
      // plus / selected / Add / destructive emphasis only.
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? flow.blueBase.withValues(alpha: 0.45)
                : flow.blueBase,
          ),
          foregroundColor: const WidgetStatePropertyAll(BtFlowColors.ivory),
          overlayColor: WidgetStatePropertyAll(
              flow.blueCurrentBright.withValues(alpha: 0.45)),
          textStyle: const WidgetStatePropertyAll(flowButtonText),
          minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
          padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
          shape: const WidgetStatePropertyAll(flowPillShape),
          elevation: const WidgetStatePropertyAll(0),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor:
              WidgetStatePropertyAll(light ? flow.blueBase : flow.beige),
          overlayColor:
              WidgetStatePropertyAll(flow.beige.withValues(alpha: 0.14)),
          side: WidgetStatePropertyAll(
              BorderSide(color: flow.beige.withValues(alpha: 0.55))),
          textStyle: const WidgetStatePropertyAll(flowButtonText),
          minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
          padding: const WidgetStatePropertyAll(
              EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
          shape: const WidgetStatePropertyAll(flowPillShape),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor:
              WidgetStatePropertyAll(light ? flow.blueBase : flow.beige),
          overlayColor:
              WidgetStatePropertyAll(flow.beige.withValues(alpha: 0.12)),
          textStyle: const WidgetStatePropertyAll(flowButtonText),
          minimumSize: const WidgetStatePropertyAll(Size(64, 48)),
          shape: const WidgetStatePropertyAll(flowPillShape),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(
              light ? const Color(0xFF052138) : BtFlowColors.ivory),
          overlayColor:
              WidgetStatePropertyAll(flow.blueCurrent.withValues(alpha: 0.35)),
          minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(BtFlowColors.ivory),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? flow.toggleOnTrack
              : flow.toggleOffTrack,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? flow.selectedSurface
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? flow.selectedInk
                : flow.segmentInk,
          ),
          overlayColor:
              WidgetStatePropertyAll(flow.blueCurrent.withValues(alpha: 0.25)),
          side: WidgetStatePropertyAll(BorderSide(color: flow.fieldBorder)),
          textStyle: const WidgetStatePropertyAll(TextStyle(
            fontFamily: 'Inter',
            fontSize: 13,
            fontWeight: FontWeight.w700,
          )),
          shape: const WidgetStatePropertyAll(flowPillShape),
          minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: flow.canvas,
        elevation: 8,
        textStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          color: light ? const Color(0xFF052138) : BtFlowColors.ivory,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(22),
            topRight: Radius.circular(22),
            bottomRight: Radius.circular(22),
            bottomLeft: Radius.circular(12),
          ),
          side: BorderSide(color: flow.border),
        ),
      ),
      listTileTheme: ListTileThemeData(
        tileColor: tokens.bgCard,
        dense: tokens.listDensity == VisualDensity.compact,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.bgElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius),
        ),
      ),
    );
  }
}
