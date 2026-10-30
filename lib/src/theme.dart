import 'package:flutter/material.dart';

/// Night-navy field with a violet-to-cyan accent.
/// Dark is the primary look; light uses the same accent on a cool white.
const folioViolet = Color(0xFF7B61FF);
const folioCyan = Color(0xFF2EE6C7);
const folioGain = Color(0xFF3DDC97);
const folioLoss = Color(0xFFFF5C7A);
const folioInk = Color(0xFF0E1220);
const folioMist = Color(0xFF5C6589);
const folioPaper = Color(0xFFF3F5FB);
const folioNight = Color(0xFF070A12);
const folioCard = Color(0xFF141A2E);
const folioMistDark = Color(0xFF9AA3C7);
const folioInkDark = Color(0xFFF4F7FF);

const folioEase = Cubic(0.16, 1, 0.3, 1);
const folioMotion = Duration(milliseconds: 320);

const folioAccent = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF6D5BFF), Color(0xFF3A2E86), Color(0xFF123E48)],
);

ThemeData folioTheme({required Brightness brightness}) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: folioViolet,
    onPrimary: Colors.white,
    secondary: folioCyan,
    onSecondary: folioInk,
    error: folioLoss,
    onError: Colors.white,
    surface: dark ? folioCard : Colors.white,
    onSurface: dark ? folioInkDark : folioInk,
    surfaceContainerHighest: dark ? const Color(0xFF1C2440) : const Color(0xFFE7EAF6),
    outline: dark ? const Color(0xFF2A3354) : const Color(0xFFD9DEEF),
    outlineVariant: dark ? const Color(0xFF2A3354) : const Color(0xFFD9DEEF),
  );
  const sans = TextStyle(fontFamily: 'Manrope', height: 1.35);
  final display = sans.copyWith(
    fontFamily: 'SpaceGrotesk',
    fontWeight: FontWeight.w600,
    letterSpacing: -1.2,
    height: 1.0,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? folioNight : folioPaper,
    dividerColor: scheme.outline,
    fontFamily: 'Manrope',
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: scheme.onSurface.withValues(alpha: 0.05),
    textTheme: TextTheme(
      headlineLarge: display.copyWith(fontSize: 56, color: scheme.onSurface),
      headlineMedium: display.copyWith(fontSize: 32, letterSpacing: -0.6, color: scheme.onSurface),
      headlineSmall: display.copyWith(fontSize: 24, letterSpacing: -0.4, color: scheme.onSurface),
      titleLarge: sans.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: scheme.onSurface),
      titleMedium: sans.copyWith(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
      titleSmall: sans.copyWith(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface),
      bodyLarge: sans.copyWith(fontSize: 16, color: scheme.onSurface),
      bodyMedium: sans.copyWith(fontSize: 14, color: dark ? folioMistDark : folioMist),
      bodySmall: sans.copyWith(fontSize: 12, color: dark ? folioMistDark : folioMist),
      labelLarge: sans.copyWith(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
      labelMedium: sans.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.1,
        color: dark ? folioMistDark : folioMist,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.8)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: dark ? folioInkDark : folioInk,
      contentTextStyle: const TextStyle(fontFamily: 'Manrope', color: Colors.white),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF0C1020) : folioPaper,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(16),
        borderSide: const BorderSide(color: folioViolet, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        backgroundColor: folioViolet,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: 'Manrope',
          fontWeight: FontWeight.w700,
          fontSize: 14,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.onSurface,
        textStyle: const TextStyle(
          fontFamily: 'Manrope',
          fontWeight: FontWeight.w700,
          fontSize: 14,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: folioViolet.withValues(alpha: dark ? 0.35 : 0.16),
      disabledColor: Colors.transparent,
      labelStyle: TextStyle(fontFamily: 'Manrope', fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface),
      secondaryLabelStyle: TextStyle(fontFamily: 'Manrope', fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface),
      side: BorderSide(color: scheme.outline),
      shape: const StadiumBorder(),
      showCheckmark: false,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurface,
      textColor: scheme.onSurface,
      titleTextStyle: sans.copyWith(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
      subtitleTextStyle: sans.copyWith(fontSize: 13, color: dark ? folioMistDark : folioMist),
    ),
    dividerTheme: DividerThemeData(color: scheme.outline, space: 1, thickness: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: folioCyan),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: scheme.outline),
      ),
      textStyle: sans.copyWith(fontSize: 14, color: scheme.onSurface),
    ),
  );
}

Color gainColor(BuildContext context, num value) {
  if (value > 0) return folioGain;
  if (value < 0) return folioLoss;
  return Theme.of(context).colorScheme.onSurface;
}
