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
    final scheme = ColorScheme.fromSeed(
      seedColor: indigo,
      secondary: brightness == Brightness.dark ? flow : const Color(0xFF006876),
      onSecondary: brightness == Brightness.dark ? night : Colors.white,
      brightness: brightness,
      surface: surface,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: surface,
      appBarTheme: const AppBarTheme(centerTitle: false),
    );
  }
}
