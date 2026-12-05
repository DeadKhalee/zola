import 'package:flutter/material.dart';

/// Zola's 60 / 30 / 10 palette: warm ivory foundation, forest structure, brass accents.
class ZolaPalette {
  static const canvas = Color(0xFFF5F2E9);
  static const surface = Color(0xFFFFFEFB);
  static const forest = Color(0xFF173B32);
  static const forestSoft = Color(0xFF285348);
  static const brass = Color(0xFFC5A267);
  static const brassSoft = Color(0xFFF1E8D7);
  static const ink = Color(0xFF1C2D29);
  static const muted = Color(0xFF74817B);
  static const line = Color(0xFFE6E2D8);
  static const success = Color(0xFF34785D);
  static const danger = Color(0xFFB35443);
}

ThemeData buildZolaTheme({bool highContrast = false}) {
  final colors = ColorScheme.fromSeed(
    seedColor: ZolaPalette.forest,
    brightness: Brightness.light,
  ).copyWith(
    primary: highContrast ? const Color(0xFF092820) : ZolaPalette.forest,
    onPrimary: ZolaPalette.surface,
    secondary: ZolaPalette.brass,
    onSecondary: ZolaPalette.forest,
    surface: ZolaPalette.surface,
    onSurface: highContrast ? const Color(0xFF101713) : ZolaPalette.ink,
    error: ZolaPalette.danger,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: colors,
    scaffoldBackgroundColor: highContrast ? const Color(0xFFFDFDFB) : ZolaPalette.canvas,
    dividerColor: highContrast ? const Color(0xFF737A75) : ZolaPalette.line,
    appBarTheme: const AppBarTheme(
      backgroundColor: ZolaPalette.canvas,
      foregroundColor: ZolaPalette.forest,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: ZolaPalette.forest,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    ),
    textTheme: TextTheme(
      displaySmall: TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: -1.1, color: ZolaPalette.ink),
      headlineMedium: TextStyle(fontSize: 27, fontWeight: FontWeight.w700, letterSpacing: -0.7, color: ZolaPalette.ink),
      titleLarge: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: -0.2, color: ZolaPalette.ink),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: ZolaPalette.ink),
      bodyLarge: TextStyle(fontSize: 15, height: 1.45, color: ZolaPalette.ink),
      bodyMedium: TextStyle(fontSize: 13, height: 1.45, color: highContrast ? const Color(0xFF3F4944) : ZolaPalette.muted),
      labelLarge: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, letterSpacing: 0.1),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ZolaPalette.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      labelStyle: TextStyle(color: highContrast ? const Color(0xFF3F4944) : ZolaPalette.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: highContrast ? const Color(0xFF565E59) : ZolaPalette.line, width: highContrast ? 1.4 : 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: highContrast ? const Color(0xFF565E59) : ZolaPalette.line, width: highContrast ? 1.4 : 1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: highContrast ? const Color(0xFF092820) : ZolaPalette.forest, width: highContrast ? 2.5 : 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ZolaPalette.forest,
        foregroundColor: ZolaPalette.surface,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ZolaPalette.forest,
        side: BorderSide(color: highContrast ? const Color(0xFF565E59) : ZolaPalette.line, width: highContrast ? 1.4 : 1),
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: ZolaPalette.forest,
      indicatorColor: ZolaPalette.brass,
      elevation: 0,
      labelTextStyle: MaterialStateProperty.resolveWith((states) => TextStyle(
        color: states.contains(MaterialState.selected) ? ZolaPalette.forest : Colors.white70,
        fontSize: 11,
        fontWeight: states.contains(MaterialState.selected) ? FontWeight.w700 : FontWeight.w500,
      )),
      iconTheme: MaterialStateProperty.resolveWith((states) => IconThemeData(
        color: states.contains(MaterialState.selected) ? ZolaPalette.forest : Colors.white70,
        size: 21,
      )),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ZolaPalette.forest,
      contentTextStyle: const TextStyle(color: ZolaPalette.surface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: ZolaPalette.brass),
  );
}
