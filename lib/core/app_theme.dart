import 'package:flutter/material.dart';

abstract final class AppTheme {
  static const night = Color(0xFF0F172A);
  static const indigo = Color(0xFF6366F1);
  static const cyan = Color(0xFF06B6D4);
  static const snow = Color(0xFFF8FAFC);
  static const flow = Color(0xFF38BDF8);

  static final light = _build(Brightness.light, snow);
  static final dark = _build(Brightness.dark, night);

  static ThemeData _build(Brightness brightness, Color surface) {
    final dark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: indigo,
      secondary: dark ? flow : const Color(0xFF006876),
      onSecondary: dark ? night : Colors.white,
      brightness: brightness,
      surface: surface,
      primary: dark ? indigo : const Color(0xFF4646BA),
      onPrimary: Colors.white,
      onSurface: dark ? const Color(0xFFF1F5F9) : night,
      onSurfaceVariant: dark
          ? const Color(0xFF94A3B8)
          : const Color(0xFF475569),
      surfaceContainerLowest: dark ? const Color(0xFF111B2C) : Colors.white,
      surfaceContainerLow: dark ? const Color(0xFF151F30) : Colors.white,
      surfaceContainer: dark
          ? const Color(0xFF1E293B)
          : const Color(0xFFEEF2F7),
      outlineVariant: dark ? const Color(0xFF334155) : const Color(0xFFDBE3EE),
      secondaryContainer: dark
          ? const Color(0xFF253B62)
          : const Color(0xFFDDE8FF),
    );
    return ThemeData(
      useMaterial3: true,
      fontFamily: 'Segoe UI',
      colorScheme: scheme,
      scaffoldBackgroundColor: surface,
      appBarTheme: const AppBarTheme(centerTitle: false),
      navigationRailTheme: NavigationRailThemeData(
        indicatorColor: scheme.secondaryContainer,
        selectedIconTheme: IconThemeData(color: scheme.secondary, size: 21),
        unselectedIconTheme: IconThemeData(
          color: scheme.onSurfaceVariant,
          size: 21,
        ),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(9),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    );
  }
}
