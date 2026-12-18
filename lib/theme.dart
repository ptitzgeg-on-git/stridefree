// Colours and shapes of the whole app: white and airy by day, dark on request.
import 'package:flutter/material.dart';

import 'logo.dart';

ThemeData appTheme(Brightness b) {
  final light = b == Brightness.light;
  final seeded = ColorScheme.fromSeed(seedColor: brandLime, brightness: b);
  final cs = light
      ? seeded.copyWith(
          // The brand's lime is unreadable on white: the same hue, darker.
          primary: const Color(0xFF2B7D0C),
          onPrimary: Colors.white,
          primaryContainer: const Color(0xFFE3F7CC),
          onPrimaryContainer: const Color(0xFF173F05),
          secondaryContainer: const Color(0xFFE3F7CC),
          onSecondaryContainer: const Color(0xFF173F05),
          surface: Colors.white,
          onSurface: const Color(0xFF15180F),
          onSurfaceVariant: const Color(0xFF5C6156),
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: Colors.white,
          surfaceContainer: Colors.white,
          surfaceContainerHigh: const Color(0xFFF4F6F2),
          surfaceContainerHighest: const Color(0xFFE9ECE5),
          outline: const Color(0xFF8B9184),
          outlineVariant: const Color(0xFFE1E5DC),
        )
      : seeded;
  final base = ThemeData(useMaterial3: true, colorScheme: cs);
  final text = base.textTheme;
  TextStyle? bold(TextStyle? s, double size) =>
      s?.copyWith(fontSize: size, fontWeight: FontWeight.w800);
  return base.copyWith(
    scaffoldBackgroundColor: cs.surface,
    textTheme: text.copyWith(
      headlineMedium: bold(text.headlineMedium, 26),
      headlineSmall: bold(text.headlineSmall, 24),
      titleLarge: bold(text.titleLarge, 22),
      titleMedium: bold(text.titleMedium, 18),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: cs.surface,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      titleTextStyle: text.headlineSmall?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w800,
        color: cs.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      margin: const EdgeInsets.symmetric(vertical: 4),
      elevation: 0,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(color: cs.outlineVariant, space: 1),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: cs.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: cs.primaryContainer,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith((s) {
        final on = s.contains(WidgetState.selected);
        return TextStyle(
          fontSize: 11.5,
          fontWeight: on ? FontWeight.w800 : FontWeight.w500,
          color: on ? cs.onSurface : cs.onSurfaceVariant,
        );
      }),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: cs.surface,
      surfaceTintColor: Colors.transparent,
    ),
  );
}
