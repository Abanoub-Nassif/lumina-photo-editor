import 'package:flutter/material.dart';

class C {
  static const canvas = Color(0xFF000000);
  static const bg = Color(0xFF0F0F10);
  static const surface = Color(0xFF1A1A1C);
  static const panel = Color(0xFF232326);
  static const stroke = Color(0xFF2E2E32);
  static const track = Color(0xFF3A3A3F);
  static const text = Color(0xFFEDEDED);
  static const text2 = Color(0xFF9A9AA0);
  static const dis = Color(0xFF5C5C62);
  static const accent = Color(0xFF3D8BFF);
  static const accentP = Color(0xFF2F6FEB);
  static const danger = Color(0xFFFF5C5C);
}

ThemeData luminaTheme() => ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: C.bg,
      colorScheme: const ColorScheme.dark(primary: C.accent, surface: C.surface, onSurface: C.text, error: C.danger),
      appBarTheme: const AppBarTheme(
        backgroundColor: C.surface, elevation: 0, scrolledUnderElevation: 0, toolbarHeight: 56,
        titleTextStyle: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: C.text),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: C.surface, height: 80, indicatorColor: const Color(0x333D8BFF),
        labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12, color: C.text)),
      ),
      textTheme: const TextTheme(bodyMedium: TextStyle(fontSize: 14, color: C.text)),
      splashFactory: NoSplash.splashFactory,
    );
