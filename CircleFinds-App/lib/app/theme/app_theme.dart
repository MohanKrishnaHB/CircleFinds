import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  /// Whether the dark palette is in use. Set by ThemeController — every
  /// color below reads it, so they're getters rather than constants.
  static bool isDark = false;

  // Airbnb-style neutral palette (per design spec) — white surfaces and
  // neutral greys everywhere; blue appears only where it means something:
  // primary buttons, the active tab, stars, and selected states. A calm,
  // mid-tone blue reads as trustworthy (fitting for friends' reviews) and
  // keeps white button text readable (4.7:1). The dark palette keeps the
  // same blue on near-black greys.
  static const Color primary = Color(0xFF2F6FDE); // primaryBlue
  static Color get secondary => isDark ? const Color(0xFF8AB4F8) : const Color(0xFF1F4FA8); // blueDark — links, deeper accents
  static const Color tertiary = Color(0xFF4FA3A5); // accentTeal — a second, calmer accent
  static Color get alternate => isDark ? const Color(0xFF1B2A45) : const Color(0xFFE3ECFC); // blueLight — selected state only
  static Color get primaryText => isDark ? const Color(0xFFF2F2F2) : const Color(0xFF1F1F1F); // ink
  static Color get secondaryText => isDark ? const Color(0xFFA3A3A3) : const Color(0xFF6A6A6A); // mutedText
  static Color get primaryBackground => isDark ? const Color(0xFF121212) : const Color(0xFFFFFFFF); // background
  static Color get secondaryBackground => isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF7F7F7); // imageTile, grouped rows, soft cards

  // Additional tokens from the spec with no equivalent in the original
  // 8-color API.
  static Color get fill => isDark ? const Color(0xFF262626) : const Color(0xFFF2F2F2); // search fields, grey pills
  /// Skeleton placeholders: the shape color, and the lighter one it
  /// pulses to.
  static Color get skeleton => isDark ? const Color(0xFF2A2A2A) : const Color(0xFFE8EBF0);
  static Color get skeletonHighlight => isDark ? const Color(0xFF383838) : const Color(0xFFF4F6F9);
  static Color get separator => isDark ? const Color(0xFF333333) : const Color(0xFFDDDDDD);
  /// Rating stars stay amber — the color people expect stars to be.
  static const Color star = Color(0xFFF2B01E);
  static const Color success = Color(0xFF3FAE7A);
  static const Color error = Color(0xFFE5675A);

  /// Cards, sheets, dialogs and bars: white in light mode, a raised grey
  /// in dark mode.
  static Color get surface => isDark ? const Color(0xFF1C1C1C) : Colors.white;

  /// Text and icons on blue — white in both themes.
  static const Color onPrimary = Colors.white;

  /// The top bar title's inset on pages with no back button.
  static const double rootTitleSpacing = 16;

  /// Space under a screen's bottom action buttons, on top of the safe
  /// area, so they don't crowd the home indicator.
  static const double bottomActionsInset = 20;

  /// The confirmation toast's background, kept dark in both themes.
  static Color get toastBackground => isDark ? const Color(0xFF333333) : const Color(0xFF1F1F1F);

  static ThemeData get theme {
    final brightness = isDark ? Brightness.dark : Brightness.light;
    final base = isDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
    return base.copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        brightness: brightness,
        primary: primary,
        secondary: secondary,
        tertiary: tertiary,
        surface: primaryBackground,
        // Dark mode only: keep light mode's exact seeded text colors.
        onSurface: isDark ? primaryText : null,
        onPrimary: onPrimary,
      ),
      scaffoldBackgroundColor: primaryBackground,
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: primary,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppTheme.surface,
        indicatorColor: alternate,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? primary
                : secondaryText,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => GoogleFonts.inter(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? primaryText
                : secondaryText,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      // Secondary buttons: blue text inside a matching blue border (the
      // Material default is a grey border). Disabled ones — mostly status
      // buttons like "Following" / "Requested" — stay blue, just lighter.
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? primary.withValues(alpha: 0.6)
                : primary,
          ),
          side: WidgetStateProperty.resolveWith(
            (states) => BorderSide(
              color: states.contains(WidgetState.disabled)
                  ? primary.withValues(alpha: 0.45)
                  : primary,
              width: 1.5,
            ),
          ),
          textStyle: WidgetStatePropertyAll(
            GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      // Suggestion chips (quick searches): blue text and icon in a light
      // blue border, the same family as the secondary buttons.
      chipTheme: ChipThemeData(
        side: BorderSide(color: primary.withValues(alpha: 0.45)),
        labelStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600, color: primary),
        iconTheme: const IconThemeData(color: primary),
      ),
      textTheme: TextTheme(
        displayLarge: GoogleFonts.interTight(
          fontSize: 48,
          fontWeight: FontWeight.w700,
          color: primaryText,
        ),
        displayMedium: GoogleFonts.interTight(
          fontSize: 36,
          fontWeight: FontWeight.w700,
          color: primaryText,
        ),
        headlineMedium: GoogleFonts.interTight(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: primaryText,
        ),
        titleLarge: GoogleFonts.interTight(
          fontSize: 22,
          fontWeight: FontWeight.w600,
          color: primaryText,
        ),
        titleMedium: GoogleFonts.inter(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: primaryText,
        ),
        bodyLarge: GoogleFonts.inter(
          fontSize: 16,
          color: primaryText,
          height: 1.35,
        ),
        bodyMedium: GoogleFonts.inter(
          fontSize: 14,
          color: primaryText,
          height: 1.3,
        ),
        bodySmall: GoogleFonts.inter(
          fontSize: 12,
          color: secondaryText,
          height: 1.25,
        ),
        labelMedium: GoogleFonts.inter(
          fontSize: 12,
          color: secondaryText,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: fill,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: primary, width: 1.5),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: primaryBackground,
        foregroundColor: primaryText,
        elevation: 0,
        // Left-aligned on every platform (iOS would otherwise center it),
        // sitting close to the back arrow: a narrow back-button slot and
        // no extra spacing after it. Pages with no back button set
        // [rootTitleSpacing] to keep the title off the screen edge.
        centerTitle: false,
        leadingWidth: 44,
        titleSpacing: 0,
        // Material 3 otherwise tints/elevates the bar once content scrolls
        // under it — keep it the same flat color at all times.
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        titleTextStyle: GoogleFonts.interTight(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          color: primaryText,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: separator,
        thickness: 1,
        space: 1,
      ),
      // Without this, AlertDialog's title falls back to the Material3
      // default (textTheme.headlineSmall) — a style this custom TextTheme
      // never sets, so it renders via an unstyled fallback that shows up
      // white/illegible instead of inheriting primaryText like every other
      // heading in the app.
      dialogTheme: DialogThemeData(
        backgroundColor: AppTheme.surface,
        titleTextStyle: GoogleFonts.interTight(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: primaryText,
        ),
        contentTextStyle: GoogleFonts.inter(
          fontSize: 14,
          color: primaryText,
          height: 1.4,
        ),
      ),
    );
  }
}
