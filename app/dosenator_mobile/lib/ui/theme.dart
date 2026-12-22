// Palette and type of the DOSENATOR-RAG deck (Tailwind slate/amber/sky,
// Plus Jakarta Sans).
import 'package:flutter/material.dart';

class C {
  static const navy = Color(0xFF0F172A);
  static const slate800 = Color(0xFF1E293B);
  static const slate700 = Color(0xFF334155);
  static const slate600 = Color(0xFF475569);
  static const slate500 = Color(0xFF64748B);
  static const slate400 = Color(0xFF94A3B8);
  static const slate300 = Color(0xFFCBD5E1);
  static const slate200 = Color(0xFFE2E8F0);
  static const slate100 = Color(0xFFF1F5F9);
  static const slate50 = Color(0xFFF8FAFC);
  static const amber = Color(0xFFF59E0B);
  static const amber700 = Color(0xFFB45309);
  static const amber100 = Color(0xFFFEF3C7);
  static const sky = Color(0xFF0284C7);
  static const sky400 = Color(0xFF38BDF8);
  static const sky300 = Color(0xFF7DD3FC);
  static const sky200 = Color(0xFFBAE6FD);
  static const sky100 = Color(0xFFE0F2FE);
  static const green = Color(0xFF34D399);
  static const green600 = Color(0xFF16A34A);
  static const green100 = Color(0xFFDCFCE7);
  static const red = Color(0xFFEF4444);
  static const red100 = Color(0xFFFEE2E2);
  static const violet = Color(0xFF8B5CF6);
  static const violet100 = Color(0xFFEDE9FE);

  static Color urgency(int score) {
    if (score >= 70) return red;
    if (score >= 55) return amber;
    if (score >= 42) return const Color(0xFFEAB308);
    if (score >= 28) return sky400;
    return green;
  }
}

ThemeData buildTheme() {
  const font = 'PlusJakartaSans';
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: font,
    colorScheme: ColorScheme.fromSeed(
      seedColor: C.sky,
      primary: C.sky,
      secondary: C.amber,
      surface: Colors.white,
      brightness: Brightness.light,
    ),
    scaffoldBackgroundColor: C.slate50,
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: C.navy,
      foregroundColor: Colors.white,
      elevation: 0,
      centerTitle: false,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.white,
      indicatorColor: C.amber100,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: font,
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            color: s.contains(WidgetState.selected) ? C.navy : C.slate500,
          )),
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(color: s.contains(WidgetState.selected) ? C.amber700 : C.slate500)),
    ),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: C.slate200),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.slate300)),
      enabledBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.slate300)),
      focusedBorder:
          OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: C.sky, width: 1.6)),
      hintStyle: const TextStyle(color: C.slate400, fontSize: 14),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: C.navy,
        foregroundColor: Colors.white,
        textStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w700, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: C.navy,
        side: const BorderSide(color: C.slate300),
        textStyle: const TextStyle(fontFamily: font, fontWeight: FontWeight.w600, fontSize: 13.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      labelStyle: const TextStyle(fontFamily: font, fontSize: 12.5, color: C.slate700),
      side: const BorderSide(color: C.slate200),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: C.navy),
    dividerTheme: const DividerThemeData(color: C.slate200, space: 1),
    sliderTheme: const SliderThemeData(activeTrackColor: C.sky, thumbColor: C.sky),
  );
}
