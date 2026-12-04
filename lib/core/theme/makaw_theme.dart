import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

/// Makaw token-driven design system root (`UI0` / `ST0`).
///
/// Provides matching Light and Dark themes for both `ShadApp` and `MaterialApp`,
/// including high-contrast `popupMenuTheme`, `dialogTheme`, and `bottomSheetTheme`,
/// plus dark-cinematic constants for full-screen media players.
class MakawTheme {
  MakawTheme._();

  static const Color darkBg = Color(0xFF0B1120);
  static const Color darkSurface = Color(0xFF1E293B);
  static const Color darkPopupBg = Color(0xFF1A2238);
  static const Color darkMutedText = Color(0xFF94A3B8);
  static const Color darkBorder = Color(0xFF334155);

  static const Color lightBg = Color(0xFFF1F5F9);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightMutedText = Color(0xFF475569);
  static const Color lightBorder = Color(0xFFE2E8F0);

  static const Color brandIndigo = Color(0xFF6366F1);
  static const Color brandIndigoLight = Color(0xFF818CF8);
  static const Color brandSky = Color(0xFF38BDF8);
  static const Color brandSkyDark = Color(0xFF0284C7);
  static const Color brandTeal = Color(0xFF14B8A6);

  /// Makaw Deep Slate dark theme for `ShadApp`.
  static ShadThemeData get darkTheme {
    return ShadThemeData(
      brightness: Brightness.dark,
      colorScheme: const ShadSlateColorScheme.dark(
        background: Color(0xFF0B1121),
        foreground: Color(0xFFF8FAFC),
        card: Color(0xFF16213A),
        cardForeground: Color(0xFFF8FAFC),
        popover: darkPopupBg,
        popoverForeground: Color(0xFFF8FAFC),
        primary: brandSky,
        primaryForeground: Color(0xFF06121F),
        secondary: darkSurface,
        secondaryForeground: Color(0xFFF8FAFC),
        muted: darkSurface,
        mutedForeground: darkMutedText,
        accent: darkSurface,
        accentForeground: Color(0xFFF8FAFC),
        destructive: Color(0xFFEF4444),
        destructiveForeground: Color(0xFFF8FAFC),
        border: Color(0x1AFFFFFF),
        input: Color(0x1AFFFFFF),
        ring: brandSky,
        selection: Color(0xFF2B5A83),
      ),
      textTheme: ShadTextTheme(family: 'Outfit'),
      radius: const BorderRadius.all(Radius.circular(10)),
      cardTheme: const ShadCardTheme(
        radius: BorderRadius.all(Radius.circular(16)),
        padding: EdgeInsets.all(16),
      ),
    );
  }

  /// Makaw crisp Slate light theme for `ShadApp`.
  static ShadThemeData get lightTheme {
    return ShadThemeData(
      brightness: Brightness.light,
      colorScheme: const ShadSlateColorScheme.light(
        background: lightBg,
        foreground: Color(0xFF0F172A),
        card: lightSurface,
        cardForeground: Color(0xFF0F172A),
        popover: lightSurface,
        popoverForeground: Color(0xFF0F172A),
        primary: brandSkyDark,
        primaryForeground: Colors.white,
        secondary: Color(0xFFE2E8F0),
        secondaryForeground: Color(0xFF0F172A),
        muted: Color(0xFFE2E8F0),
        mutedForeground: lightMutedText,
        accent: Color(0xFFE2E8F0),
        accentForeground: Color(0xFF0F172A),
        destructive: Color(0xFFDC2626),
        destructiveForeground: Colors.white,
        border: lightBorder,
        input: lightBorder,
        ring: brandSkyDark,
        selection: Color(0xFFBAE6FD),
      ),
      textTheme: ShadTextTheme(family: 'Outfit'),
      radius: const BorderRadius.all(Radius.circular(10)),
      cardTheme: const ShadCardTheme(
        radius: BorderRadius.all(Radius.circular(16)),
        padding: EdgeInsets.all(16),
      ),
    );
  }

  static SnackBarThemeData get _snackBarTheme => SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xF0141928),
        contentTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: brandIndigoLight,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: brandIndigoLight.withValues(alpha: 0.35)),
        ),
        elevation: 8,
      );

  /// Light `MaterialApp` theme with crisp popup menus, dialogs, and switches.
  static ThemeData get materialLightTheme {
    return ThemeData.light().copyWith(
      scaffoldBackgroundColor: lightBg,
      primaryColor: const Color(0xFFE2E8F0),
      colorScheme: const ColorScheme.light(
        primary: brandIndigo,
        secondary: brandSkyDark,
        surface: lightSurface,
        onSurface: Color(0xFF0F172A),
      ),
      cardColor: lightSurface,
      dividerColor: lightBorder,
      appBarTheme: const AppBarTheme(
        backgroundColor: lightSurface,
        foregroundColor: Color(0xFF0F172A),
        elevation: 0,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: lightSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: lightBorder),
        ),
        textStyle: const TextStyle(color: Color(0xFF0F172A), fontSize: 14),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: lightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titleTextStyle: const TextStyle(
          color: Color(0xFF0F172A),
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: const TextStyle(color: lightMutedText, fontSize: 14),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: lightSurface,
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: lightMutedText,
        textColor: Color(0xFF0F172A),
      ),
      snackBarTheme: _snackBarTheme,
    );
  }

  /// Dark `MaterialApp` theme (also wraps dark-cinematic Music & Video players).
  static ThemeData get materialDarkTheme {
    return ThemeData.dark().copyWith(
      scaffoldBackgroundColor: darkBg,
      primaryColor: darkSurface,
      colorScheme: const ColorScheme.dark(
        primary: brandSky,
        secondary: brandIndigo,
        surface: darkSurface,
        onSurface: Colors.white,
      ),
      cardColor: const Color(0xFF1A1A2E),
      dividerColor: darkBorder,
      appBarTheme: const AppBarTheme(
        backgroundColor: darkSurface,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: darkPopupBg,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 14),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: darkPopupBg,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: const TextStyle(color: Colors.white70, fontSize: 14),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF131B2E),
        surfaceTintColor: Colors.transparent,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: Colors.white70,
        textColor: Colors.white,
      ),
      snackBarTheme: _snackBarTheme,
    );
  }
}

/// Unified light/dark color tokens shared across all app surfaces (`ST1`).
@immutable
class MakawColors {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color surfaceHigh;
  final Color popupBg;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color textSubtle;
  final Color accent;
  final Color accentIndigo;
  final Color accentTeal;

  const MakawColors({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceHigh,
    required this.popupBg,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.textSubtle,
    required this.accent,
    required this.accentIndigo,
    required this.accentTeal,
  });

  static const dark = MakawColors(
    isDark: true,
    bg: Color(0xFF0F172A),
    surface: MakawTheme.darkSurface,
    surfaceAlt: Color(0xFF131B2E),
    surfaceHigh: Color(0xFF334155),
    popupBg: MakawTheme.darkPopupBg,
    border: Color(0x14FFFFFF),
    textPrimary: Colors.white,
    textSecondary: Color(0xFFE2E8F0),
    textMuted: MakawTheme.darkMutedText,
    textSubtle: Colors.white54,
    accent: MakawTheme.brandSky,
    accentIndigo: MakawTheme.brandIndigoLight,
    accentTeal: MakawTheme.brandTeal,
  );

  static const light = MakawColors(
    isDark: false,
    bg: MakawTheme.lightBg,
    surface: MakawTheme.lightSurface,
    surfaceAlt: Color(0xFFF8FAFC),
    surfaceHigh: Color(0xFFE2E8F0),
    popupBg: MakawTheme.lightSurface,
    border: MakawTheme.lightBorder,
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF1E293B),
    textMuted: MakawTheme.lightMutedText,
    textSubtle: Color(0xFF64748B),
    accent: MakawTheme.brandSkyDark,
    accentIndigo: MakawTheme.brandIndigo,
    accentTeal: Color(0xFF0F766E),
  );

  Color get borderStrong =>
      isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1);
  Color get divider =>
      isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);

  static MakawColors of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}
