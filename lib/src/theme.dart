import 'package:flutter/material.dart';

/// Warm paper and near-black ink, with one green used only for gains.
const ink = Color(0xFF161513);
const paper = Color(0xFFF4F1EA);
const paperRaised = Color(0xFFFBFAF7);
const line = Color(0xFFE4DFD4);
const mist = Color(0xFF6E6A63);
const gain = Color(0xFF0F7A4A);
const loss = Color(0xFFB23A3A);

const inkDark = Color(0xFFF3F0E8);
const paperDark = Color(0xFF0C0C0B);
const paperRaisedDark = Color(0xFF161614);
const lineDark = Color(0xFF2A2926);
const mistDark = Color(0xFF9A958C);
const gainDark = Color(0xFF7DCEA5);
const lossDark = Color(0xFFF0A097);

const folioEase = Cubic(0.22, 1, 0.36, 1);
const folioMotion = Duration(milliseconds: 280);

ThemeData folioTheme({required Brightness brightness}) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme(
    brightness: brightness,
    primary: dark ? gainDark : gain,
    onPrimary: dark ? ink : Colors.white,
    secondary: dark ? inkDark : ink,
    onSecondary: dark ? ink : paperRaised,
    error: dark ? lossDark : loss,
    onError: dark ? ink : Colors.white,
    surface: dark ? paperRaisedDark : paperRaised,
    onSurface: dark ? inkDark : ink,
    surfaceContainerHighest: dark ? const Color(0xFF1E1E1B) : const Color(0xFFEFEBE3),
    outline: dark ? lineDark : line,
    outlineVariant: dark ? lineDark : line,
  );
  const sans = TextStyle(fontFamily: 'Outfit', height: 1.35);
  final display = sans.copyWith(
    fontFamily: 'Fraunces',
    fontWeight: FontWeight.w500,
    letterSpacing: -0.8,
    height: 1.02,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: dark ? paperDark : paper,
    dividerColor: scheme.outline,
    fontFamily: 'Outfit',
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: (dark ? Colors.white : ink).withValues(alpha: 0.04),
    textTheme: TextTheme(
      headlineLarge: display.copyWith(fontSize: 64),
      headlineMedium: display.copyWith(fontSize: 34, letterSpacing: -0.4),
      headlineSmall: display.copyWith(fontSize: 26, letterSpacing: -0.3),
      titleLarge: sans.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
      titleMedium: sans.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      titleSmall: sans.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
      bodyLarge: sans.copyWith(fontSize: 16),
      bodyMedium: sans.copyWith(fontSize: 14, color: dark ? mistDark : mist),
      bodySmall: sans.copyWith(fontSize: 12, color: dark ? mistDark : mist),
      labelLarge: sans.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
      labelMedium: sans.copyWith(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.4),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.7)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xFF10100E) : paper,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.outline),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: scheme.onSurface, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        backgroundColor: dark ? inkDark : ink,
        foregroundColor: dark ? ink : paperRaised,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: 'Outfit',
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.onSurface,
        textStyle: const TextStyle(
          fontFamily: 'Outfit',
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: dark ? const Color(0xFF243028) : const Color(0xFFE5F2EA),
      disabledColor: Colors.transparent,
      labelStyle: TextStyle(fontFamily: 'Outfit', fontSize: 13, color: scheme.onSurface),
      secondaryLabelStyle: TextStyle(fontFamily: 'Outfit', fontSize: 13, color: scheme.onSurface),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
      side: BorderSide(color: scheme.outline),
      shape: const StadiumBorder(),
      showCheckmark: false,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurface,
      textColor: scheme.onSurface,
      titleTextStyle: sans.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      subtitleTextStyle: sans.copyWith(fontSize: 13, color: dark ? mistDark : mist),
    ),
    dividerTheme: DividerThemeData(color: scheme.outline, space: 1, thickness: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.onSurface,
      linearTrackColor: scheme.outline,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outline),
      ),
      textStyle: sans.copyWith(fontSize: 14, color: scheme.onSurface),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
        TargetPlatform.fuchsia: FadeUpwardsPageTransitionsBuilder(),
      },
    ),
  );
}

Color gainColor(BuildContext context, num value) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  if (value > 0) return dark ? gainDark : gain;
  if (value < 0) return dark ? lossDark : loss;
  return Theme.of(context).colorScheme.onSurface;
}
