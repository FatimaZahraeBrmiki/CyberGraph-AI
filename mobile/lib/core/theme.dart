import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

/// Central visual language for CyberGraph AI.
///
/// The palette deliberately separates data categories (entity types) from the
/// brand accent so graph content is always recognisable, in both themes.
class CyberGraphTheme {
  const CyberGraphTheme._();

  static const seed = Color(0xFF0B84F3);
  static const accent = Color(0xFF22D3EE);
  static const sidebarStart = Color(0xFF08111F);
  static const sidebarEnd = Color(0xFF0B1729);

  static ThemeData light() => _build(Brightness.light);

  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final base = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: brightness,
    );
    final scheme = base.copyWith(
      primary: isDark ? const Color(0xFF56C8FF) : const Color(0xFF0A63D8),
      onPrimary: isDark ? const Color(0xFF001A2C) : Colors.white,
      primaryContainer: isDark ? const Color(0xFF063A57) : const Color(0xFFD9EBFF),
      onPrimaryContainer: isDark ? const Color(0xFFBDE9FF) : const Color(0xFF001C38),
      secondary: isDark ? const Color(0xFF39E0C8) : const Color(0xFF087E72),
      tertiary: isDark ? const Color(0xFF9DB7FF) : const Color(0xFF4B5FCC),
      surface: isDark ? const Color(0xFF0B1322) : const Color(0xFFFFFFFF),
      onSurface: isDark ? const Color(0xFFE8EEF9) : const Color(0xFF111B2E),
      surfaceContainerLowest: isDark ? const Color(0xFF070D18) : const Color(0xFFFFFFFF),
      surfaceContainerLow: isDark ? const Color(0xFF0E192B) : const Color(0xFFF7FAFE),
      surfaceContainer: isDark ? const Color(0xFF111E33) : const Color(0xFFF0F5FC),
      surfaceContainerHigh: isDark ? const Color(0xFF16243B) : const Color(0xFFE8EFF9),
      surfaceContainerHighest: isDark ? const Color(0xFF1B2B45) : const Color(0xFFDFE8F5),
      outline: isDark ? const Color(0xFF7086A6) : const Color(0xFF6C7C94),
      outlineVariant: isDark ? const Color(0xFF223550) : const Color(0xFFD6E1EF),
      error: isDark ? const Color(0xFFFF8891) : const Color(0xFFB4232F),
      onError: isDark ? const Color(0xFF3A0008) : Colors.white,
      errorContainer: isDark ? const Color(0xFF4A1119) : const Color(0xFFFFE8EA),
      onErrorContainer: isDark ? const Color(0xFFFFD9DD) : const Color(0xFF5E0A12),
    );

    final textTheme = Typography.material2021(platform: defaultTargetPlatform).black
        .apply(
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        )
        .copyWith(
          headlineLarge: TextStyle(
            fontSize: 34,
            height: 1.08,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            color: scheme.onSurface,
          ),
          headlineMedium: TextStyle(
            fontSize: 27,
            height: 1.12,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
            color: scheme.onSurface,
          ),
          headlineSmall: TextStyle(
            fontSize: 22,
            height: 1.2,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: scheme.onSurface,
          ),
          titleLarge: TextStyle(
            fontSize: 19,
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
          titleMedium: TextStyle(
            fontSize: 15.5,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
          titleSmall: TextStyle(
            fontSize: 13.5,
            height: 1.3,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
          bodyLarge: TextStyle(fontSize: 15, height: 1.5, color: scheme.onSurface),
          bodyMedium: TextStyle(fontSize: 13.8, height: 1.5, color: scheme.onSurface),
          bodySmall: TextStyle(fontSize: 12.2, height: 1.45, color: scheme.onSurfaceVariant),
          labelLarge: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
            color: scheme.onSurface,
          ),
          labelMedium: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
            color: scheme.onSurfaceVariant,
          ),
          labelSmall: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.3,
            color: scheme.onSurfaceVariant,
          ),
        );

    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: BorderSide(color: scheme.outlineVariant),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? const Color(0xFF070D18) : const Color(0xFFF4F7FC),
      textTheme: textTheme,
      visualDensity: VisualDensity.adaptivePlatformDensity,
      splashFactory: InkSparkle.splashFactory,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: cardShape,
        clipBehavior: Clip.antiAlias,
      ),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: isDark ? const Color(0xFF070D18) : const Color(0xFFF4F7FC),
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        titleTextStyle: textTheme.titleLarge,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? const Color(0xFF101C2F) : Colors.white,
        hintStyle: textTheme.bodyMedium?.copyWith(color: scheme.outline),
        labelStyle: textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.error, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        side: BorderSide(color: scheme.outlineVariant),
        backgroundColor: scheme.surfaceContainerLow,
        labelStyle: textTheme.labelSmall?.copyWith(color: scheme.onSurface),
        padding: const EdgeInsets.symmetric(horizontal: 2),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
        subtitleTextStyle: textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        minVerticalPadding: 10,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: isDark ? const Color(0xFF1A2A43) : const Color(0xFF152238),
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: Colors.white),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: scheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        showDragHandle: true,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: CyberGraphTheme.sidebarStart,
        surfaceTintColor: Colors.transparent,
        width: 304,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        circularTrackColor: scheme.surfaceContainerHighest,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF20324D) : const Color(0xFF152238),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 11.5),
        waitDuration: const Duration(milliseconds: 500),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(scheme.outline.withValues(alpha: 0.45)),
        radius: const Radius.circular(8),
        thickness: const WidgetStatePropertyAll(6),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}

/// Data-category colours. These intentionally match the legend used by the
/// Graph Explorer and the Evidence Graph Path cards.
Color entityColor(String type) {
  return switch (type.toUpperCase()) {
    'CVE' => const Color(0xFFE53935),
    'CWE' => const Color(0xFFF57C00),
    'CAPEC' => const Color(0xFF8E24AA),
    'TECHNIQUE' => const Color(0xFF1E88E5),
    'MITIGATION' => const Color(0xFF2E7D32),
    'GROUP' => const Color(0xFF00897B),
    'PACKAGE' => const Color(0xFF607D8B),
    'PATH' => const Color(0xFF546E7A),
    'ANALYTICS' => const Color(0xFF6D4C41),
    _ => const Color(0xFF78909C),
  };
}

IconData entityIcon(String type) {
  return switch (type.toUpperCase()) {
    'CVE' => Icons.bug_report_outlined,
    'CWE' => Icons.account_tree_outlined,
    'CAPEC' => Icons.gpp_maybe_outlined,
    'TECHNIQUE' => Icons.terminal_outlined,
    'MITIGATION' => Icons.shield_outlined,
    'GROUP' => Icons.groups_outlined,
    'PACKAGE' => Icons.inventory_2_outlined,
    'PATH' => Icons.alt_route,
    'ANALYTICS' => Icons.insights_outlined,
    _ => Icons.hub_outlined,
  };
}

Color severityColor(String? severity) {
  return switch ((severity ?? '').toUpperCase()) {
    'CRITICAL' => const Color(0xFFD32F2F),
    'HIGH' => const Color(0xFFE65100),
    'MEDIUM' => const Color(0xFFB28704),
    'LOW' => const Color(0xFF2E7D32),
    'NONE' => const Color(0xFF607D8B),
    _ => const Color(0xFF78909C),
  };
}

/// Official relationships are green; anything derived/inferred is amber so it
/// can never be mistaken for a first-party graph fact.
Color confidenceColor(String? confidence) {
  final value = (confidence ?? '').toLowerCase();
  if (value.contains('official') || value.contains('verified')) {
    return const Color(0xFF2E7D32);
  }
  if (value.contains('derived') || value.contains('inferred')) {
    return const Color(0xFFB45309);
  }
  if (value.contains('mapped')) return const Color(0xFF1565C0);
  return const Color(0xFF607D8B);
}
