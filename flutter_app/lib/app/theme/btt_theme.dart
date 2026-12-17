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
import 'package:flutter/material.dart';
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

  static BttThemeTokens get tokens => tokensFor(currentVariant);

  /// Swaps the whole palette to [variant]. Idempotent and cheap; call
  /// it before the first build and on every theme change, then rebuild
  /// the app (the MaterialApp watches the theme provider).
  static void applyVariant(BttThemeVariant variant) {
    final t = tokensFor(variant);
    currentVariant = variant;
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
  }) {
    final base = ThemeData.dark().textTheme;
    return buildDarkThemeFromTextThemes(
      variant: variant,
      bodyTextTheme: base.apply(
        fontFamily: customFontFamily ?? 'btsansfont',
        fontFamilyFallback: const ['Roboto', 'sans-serif'],
      ),
      displayStyle: customFontFamily != null
          ? TextStyle(
              fontFamily: customFontFamily,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            )
          : const TextStyle(
              fontFamily: 'btsansfont',
              fontFamilyFallback: ['Roboto', 'sans-serif'],
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            ),
      displayItalicStyle: customFontFamily != null
          ? TextStyle(
              fontFamily: customFontFamily,
              fontWeight: FontWeight.w600,
              fontStyle: FontStyle.italic,
            )
          : const TextStyle(
              fontFamily: 'btsansfont',
              fontFamilyFallback: ['Roboto', 'sans-serif'],
              fontWeight: FontWeight.w700,
              fontStyle: FontStyle.italic,
            ),
      monoTextTheme: base.apply(fontFamily: 'btsansfont'),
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
  }) {
    final tokens = tokensFor(variant);
    final baseText = bodyTextTheme;
    final monoLabel = monoTextTheme.labelSmall?.copyWith(
      fontSize: 11.5,
      fontWeight: FontWeight.w500,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: Colors.transparent, // living sea behind shell
      colorScheme: ColorScheme.dark(
        primary: tokens.accentPink,
        secondary: tokens.accentViolet,
        tertiary: tokens.accentMagenta,
        surface: tokens.bgElevated,
        error: tokens.danger,
        onPrimary: tokens.bgObsidian,
        onSecondary: tokens.bgObsidian,
        onSurface: tokens.textPrimary,
      ),
      textTheme: baseText.copyWith(
        displayLarge: displayStyle.copyWith(
            fontSize: 38, height: 1.05, color: tokens.textPrimary),
        displayMedium: displayStyle.copyWith(
            fontSize: 30, height: 1.08, color: tokens.textPrimary),
        headlineMedium:
            displayStyle.copyWith(fontSize: 24, color: tokens.textPrimary),
        // The gold-italic serif (greeting name, salon asides). Callers
        // set size/colour; the italic face itself is loaded here.
        headlineSmall: (displayItalicStyle ??
                displayStyle.copyWith(fontStyle: FontStyle.italic))
            .copyWith(fontSize: 24, color: tokens.gold),
        titleLarge:
            displayStyle.copyWith(fontSize: 20, color: tokens.textPrimary),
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
        thumbColor: Colors.white,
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
        selectedColor: tokens.gold.withValues(alpha: 0.22),
        disabledColor: tokens.bgCard,
        labelStyle: TextStyle(color: tokens.textSecondary, fontSize: 12.5),
        secondaryLabelStyle: TextStyle(color: tokens.gold, fontSize: 12.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.cardRadius * 0.75),
          side: BorderSide(color: tokens.borderSubtle),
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
