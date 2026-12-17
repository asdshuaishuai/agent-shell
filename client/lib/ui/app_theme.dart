import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

abstract final class AppColors {
  static const violet = Color(0xFF5B5BD6);
  static const violetSoft = Color(0xFFA5A3F5);
  static const cyan = Color(0xFF3B82F6);
  static const teal = Color(0xFF159F7A);
  static const amber = Color(0xFFD97706);
  static const rose = Color(0xFFE11D48);

  static const ink = Color(0xFF0A0C12);
  static const inkSurface = Color(0xFF121622);
  static const inkElevated = Color(0xFF191F2E);
  static const inkOutline = Color(0xFF2A3244);
  static const inkText = Color(0xFFF4F5FA);

  static const paper = Color(0xFFF6F7FB);
  static const paperSurface = Color(0xFFFFFFFF);
  static const paperElevated = Color(0xFFF0F2F9);
  static const paperOutline = Color(0xFFE3E6F0);
  static const paperText = Color(0xFF12141C);
}

ThemeData buildAppTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: AppColors.violet,
        brightness: brightness,
      ).copyWith(
        primary: dark ? AppColors.violetSoft : AppColors.violet,
        onPrimary: dark ? AppColors.ink : Colors.white,
        primaryContainer: dark
            ? const Color(0xFF2B2350)
            : const Color(0xFFEDE8FF),
        onPrimaryContainer: dark
            ? const Color(0xFFEDE8FF)
            : const Color(0xFF2A1A6B),
        secondary: dark ? AppColors.cyan : const Color(0xFF0891B2),
        onSecondary: dark ? AppColors.ink : Colors.white,
        surface: dark ? AppColors.inkSurface : AppColors.paperSurface,
        onSurface: dark ? AppColors.inkText : AppColors.paperText,
        surfaceContainerHighest: dark
            ? AppColors.inkElevated
            : AppColors.paperElevated,
        surfaceContainerHigh: dark
            ? const Color(0xFF161C2A)
            : const Color(0xFFF3F5FB),
        outline: dark ? AppColors.inkOutline : AppColors.paperOutline,
        outlineVariant: dark
            ? const Color(0xFF1E2534)
            : const Color(0xFFEDF0F7),
        tertiaryContainer: dark
            ? const Color(0xFF3A2A12)
            : const Color(0xFFFFF3DA),
        onTertiaryContainer: dark
            ? const Color(0xFFFFE0A3)
            : const Color(0xFF5A3B00),
        errorContainer: dark
            ? const Color(0xFF3A1D24)
            : const Color(0xFFFFE4E8),
        onErrorContainer: dark
            ? const Color(0xFFFFB4C0)
            : const Color(0xFF6A1220),
      );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
  );

  final text = base.textTheme.copyWith(
    displaySmall: base.textTheme.displaySmall?.copyWith(
      fontSize: 32,
      height: 1.05,
      fontWeight: FontWeight.w700,
      letterSpacing: -1.2,
    ),
    headlineSmall: base.textTheme.headlineSmall?.copyWith(
      fontSize: 24,
      height: 1.15,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.6,
    ),
    titleLarge: base.textTheme.titleLarge?.copyWith(
      fontSize: 20,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleMedium: base.textTheme.titleMedium?.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
    ),
    titleSmall: base.textTheme.titleSmall?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 15.5, height: 1.45),
    bodyMedium: base.textTheme.bodyMedium?.copyWith(fontSize: 14, height: 1.45),
    bodySmall: base.textTheme.bodySmall?.copyWith(fontSize: 12.5, height: 1.4),
    labelLarge: base.textTheme.labelLarge?.copyWith(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    ),
    labelMedium: base.textTheme.labelMedium?.copyWith(
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
    labelSmall: base.textTheme.labelSmall?.copyWith(
      fontSize: 10.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.2,
    ),
  );

  final radius = BorderRadius.circular(14);
  final border = BorderSide(
    color: scheme.outline.withValues(alpha: dark ? 0.9 : 0.85),
  );

  return base.copyWith(
    scaffoldBackgroundColor: dark ? AppColors.ink : AppColors.paper,
    textTheme: text,
    appBarTheme: AppBarThemeData(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
      iconTheme: IconThemeData(color: scheme.onSurface),
    ),
    cardTheme: CardThemeData(
      color: dark
          ? const Color(0xFF171D2B).withValues(alpha: 0.94)
          : AppColors.paperSurface.withValues(alpha: 0.94),
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: radius, side: border),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: dark
          ? AppColors.inkElevated.withValues(alpha: 0.65)
          : AppColors.paperElevated.withValues(alpha: 0.65),
      hintStyle: text.bodyMedium?.copyWith(
        color: scheme.onSurface.withValues(alpha: 0.45),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.6)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.4),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: text.labelLarge,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: scheme.outline),
        textStyle: text.labelLarge,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: text.labelLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: dark ? AppColors.inkElevated : AppColors.paperElevated,
      side: BorderSide(color: scheme.outline.withValues(alpha: 0.7)),
      labelStyle: text.labelMedium,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? AppColors.inkSurface : AppColors.paperSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? AppColors.inkSurface : AppColors.paperSurface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: Colors.black.withValues(alpha: 0.45),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? AppColors.inkElevated : AppColors.paperText,
      contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outline.withValues(alpha: 0.7),
      thickness: 1,
      space: 1,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: dark ? AppColors.inkElevated : AppColors.paperSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: text.bodyMedium,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: ZoomPageTransitionsBuilder(),
      },
    ),
  );
}
