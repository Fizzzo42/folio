import 'package:flutter/material.dart';

const ink = Color(0xFF1B2421);
const spruce = Color(0xFF1E5C45);
const spruceDeep = Color(0xFF10281F);
const gold = Color(0xFF8A5A12);
const loss = Color(0xFF8C342C);
const paper = Color(0xFFF6F3EC);
const canvas = Color(0xFFE7E2D6);
const line = Color(0xFFDDD6C8);

ThemeData folioTheme({required Brightness brightness}) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: dark ? const Color(0xFF8FCBB0) : spruce,
    onPrimary: dark ? spruceDeep : Colors.white,
    secondary: dark ? const Color(0xFFE2B15A) : gold,
    onSecondary: dark ? spruceDeep : Colors.white,
    error: dark ? const Color(0xFFFF8B7B) : loss,
    onError: dark ? spruceDeep : Colors.white,
    surface: dark ? const Color(0xFF1C2420) : paper,
    onSurface: dark ? const Color(0xFFE7EDE8) : ink,
  );
  final sans = const TextStyle(fontFamily: 'SourceSans3', color: null);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? const Color(0xFF121614) : canvas,
    dividerColor: dark ? const Color(0xFF2C3832) : line,
    fontFamily: 'SourceSans3',
    textTheme: TextTheme(
      headlineLarge: sans.copyWith(fontFamily: 'Fraunces', fontSize: 40, fontWeight: FontWeight.w600, height: 1.05),
      headlineMedium: sans.copyWith(fontFamily: 'Fraunces', fontSize: 28, fontWeight: FontWeight.w600, height: 1.1),
      headlineSmall: sans.copyWith(fontFamily: 'Fraunces', fontSize: 22, fontWeight: FontWeight.w600),
      titleLarge: sans.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      titleMedium: sans.copyWith(fontSize: 16, fontWeight: FontWeight.w600),
      bodyLarge: sans.copyWith(fontSize: 16, height: 1.4),
      bodyMedium: sans.copyWith(fontSize: 14, height: 1.4),
      bodySmall: sans.copyWith(fontSize: 12, height: 1.35),
      labelLarge: sans.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: dark ? const Color(0xFF2C3832) : line),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF161C19) : Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: scheme.outlineVariant)),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: dark ? const Color(0xFF0E1512) : spruceDeep,
      selectedIconTheme: const IconThemeData(color: Color(0xFFF3E6C8)),
      unselectedIconTheme: IconThemeData(color: const Color(0xFFF3E6C8).withValues(alpha: 0.62)),
      selectedLabelTextStyle: const TextStyle(color: Color(0xFFF3E6C8), fontFamily: 'SourceSans3', fontWeight: FontWeight.w600),
      unselectedLabelTextStyle: TextStyle(color: const Color(0xFFF3E6C8).withValues(alpha: 0.62), fontFamily: 'SourceSans3'),
      indicatorColor: const Color(0xFF244C3C),
    ),
  );
}

Color gainColor(BuildContext context, num value) {
  if (value > 0) return Theme.of(context).colorScheme.primary;
  if (value < 0) return Theme.of(context).colorScheme.error;
  return Theme.of(context).colorScheme.onSurface;
}
