import 'package:flutter/material.dart';

/// Plum night and warm apricot. Distinct from the navy/violet card.
const folioApricot = Color(0xFFFF7A59);
const folioGold = Color(0xFFFFC857);
const folioGain = Color(0xFF7DDE92);
const folioLoss = Color(0xFFFF6B8A);
const folioInk = Color(0xFF16120F);
const folioMist = Color(0xFF8A8178);
const folioPaper = Color(0xFFF6F1EA);
const folioNight = Color(0xFF120C14);
const folioCard = Color(0xFF241820);
const folioMistDark = Color(0xFFC4B8B0);
const folioInkDark = Color(0xFFF8F1EA);

const folioEase = Cubic(0.16, 1, 0.3, 1);
const folioMotion = Duration(milliseconds: 420);

ThemeData folioTheme({required Brightness brightness}) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: folioApricot,
    onPrimary: folioInk,
    secondary: folioGold,
    onSecondary: folioInk,
    error: folioLoss,
    onError: Colors.white,
    surface: dark ? folioCard : Colors.white,
    onSurface: dark ? folioInkDark : folioInk,
    surfaceContainerHighest: dark ? const Color(0xFF2E2230) : const Color(0xFFEFE6DC),
    outline: dark ? const Color(0xFF3A2C36) : const Color(0xFFE4D8CC),
    outlineVariant: dark ? const Color(0xFF3A2C36) : const Color(0xFFE4D8CC),
  );
  const sans = TextStyle(fontFamily: 'Sora', height: 1.4);
  final display = sans.copyWith(
    fontFamily: 'Syne',
    fontWeight: FontWeight.w700,
    letterSpacing: -1.4,
    height: 0.95,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? folioNight : folioPaper,
    dividerColor: scheme.outline,
    fontFamily: 'Sora',
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: scheme.onSurface.withValues(alpha: 0.04),
    textTheme: TextTheme(
      headlineLarge: display.copyWith(fontSize: 64, color: scheme.onSurface),
      headlineMedium: display.copyWith(fontSize: 34, letterSpacing: -0.8, color: scheme.onSurface),
      headlineSmall: display.copyWith(fontSize: 26, letterSpacing: -0.5, color: scheme.onSurface),
      titleLarge: sans.copyWith(fontSize: 18, fontWeight: FontWeight.w600, color: scheme.onSurface),
      titleMedium: sans.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: scheme.onSurface),
      titleSmall: sans.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurface),
      bodyLarge: sans.copyWith(fontSize: 16, color: scheme.onSurface),
      bodyMedium: sans.copyWith(fontSize: 14, color: dark ? folioMistDark : folioMist),
      bodySmall: sans.copyWith(fontSize: 12, color: dark ? folioMistDark : folioMist),
      labelLarge: sans.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: scheme.onSurface),
      labelMedium: sans.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 1.4, color: dark ? folioMistDark : folioMist),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface.withValues(alpha: dark ? 0.72 : 0.9),
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: folioApricot,
      foregroundColor: folioInk,
      elevation: 0,
      shape: CircleBorder(),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF1A1218) : folioPaper,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.outline)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(18), borderSide: BorderSide(color: scheme.outline)),
      focusedBorder: const OutlineInputBorder(
        borderRadius: BorderRadius.all(Radius.circular(18)),
        borderSide: BorderSide(color: folioApricot, width: 1.6),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        backgroundColor: folioApricot,
        foregroundColor: folioInk,
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontFamily: 'Sora', fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.onSurface,
        textStyle: const TextStyle(fontFamily: 'Sora', fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: folioApricot.withValues(alpha: 0.22),
      labelStyle: TextStyle(fontFamily: 'Sora', fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurface),
      secondaryLabelStyle: TextStyle(fontFamily: 'Sora', fontSize: 13, fontWeight: FontWeight.w600, color: scheme.onSurface),
      side: BorderSide(color: scheme.outline),
      shape: const StadiumBorder(),
      showCheckmark: false,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: sans.copyWith(fontSize: 15, fontWeight: FontWeight.w600, color: scheme.onSurface),
      subtitleTextStyle: sans.copyWith(fontSize: 13, color: dark ? folioMistDark : folioMist),
    ),
    dividerTheme: DividerThemeData(color: scheme.outline.withValues(alpha: 0.7), space: 1, thickness: 1),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      elevation: 8,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      textStyle: sans.copyWith(fontSize: 14, color: scheme.onSurface),
    ),
  );
}

Color gainColor(BuildContext context, num value) {
  if (value > 0) return folioGain;
  if (value < 0) return folioLoss;
  return Theme.of(context).colorScheme.onSurface;
}
