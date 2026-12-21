import 'package:material_ui/material_ui.dart';

class LiteJmPalette {
  const LiteJmPalette._();

  static const darkCanvas = Color(0xFF0E0F12);
  static const darkSurface = Color(0xFF16181D);
  static const darkSurfaceAlt = Color(0xFF1E2128);
  static const darkBorder = Color(0xFF272B34);
  static const darkTextPrimary = Color(0xFFF2F4F8);
  static const darkTextMuted = Color(0xFF8E95A5);
  static const darkAccent = Color(0xFFE05A47);

  static const lightCanvas = Color(0xFFF6F5F0);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurfaceAlt = Color(0xFFEEECE5);
  static const lightBorder = Color(0xFFE2DFD5);
  static const lightTextPrimary = Color(0xFF17191E);
  static const lightTextMuted = Color(0xFF6B707C);
  static const lightAccent = Color(0xFFC84936);
}

class LiteJmTheme {
  const LiteJmTheme._();

  static ThemeData dark({Color? accentOverride}) {
    final scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: accentOverride ?? LiteJmPalette.darkAccent,
      onPrimary: Colors.white,
      secondary: const Color(0xFF4F8CC9),
      onSecondary: Colors.white,
      error: const Color(0xFFE56B6F),
      onError: Colors.white,
      surface: LiteJmPalette.darkSurface,
      onSurface: LiteJmPalette.darkTextPrimary,
      surfaceContainerHighest: LiteJmPalette.darkSurfaceAlt,
      onSurfaceVariant: LiteJmPalette.darkTextMuted,
      outline: LiteJmPalette.darkBorder,
      outlineVariant: const Color(0xFF1E2129),
    );
    return _build(
      scheme: scheme,
      scaffoldBg: LiteJmPalette.darkCanvas,
      cardBg: LiteJmPalette.darkSurface,
      surfaceAlt: LiteJmPalette.darkSurfaceAlt,
      border: LiteJmPalette.darkBorder,
      textPrimary: LiteJmPalette.darkTextPrimary,
      textMuted: LiteJmPalette.darkTextMuted,
    );
  }

  static ThemeData light({Color? accentOverride}) {
    final scheme = ColorScheme(
      brightness: Brightness.light,
      primary: accentOverride ?? LiteJmPalette.lightAccent,
      onPrimary: Colors.white,
      secondary: const Color(0xFF3A6EA5),
      onSecondary: Colors.white,
      error: const Color(0xFFC53939),
      onError: Colors.white,
      surface: LiteJmPalette.lightSurface,
      onSurface: LiteJmPalette.lightTextPrimary,
      surfaceContainerHighest: LiteJmPalette.lightSurfaceAlt,
      onSurfaceVariant: LiteJmPalette.lightTextMuted,
      outline: LiteJmPalette.lightBorder,
      outlineVariant: const Color(0xFFEBE8E0),
    );
    return _build(
      scheme: scheme,
      scaffoldBg: LiteJmPalette.lightCanvas,
      cardBg: LiteJmPalette.lightSurface,
      surfaceAlt: LiteJmPalette.lightSurfaceAlt,
      border: LiteJmPalette.lightBorder,
      textPrimary: LiteJmPalette.lightTextPrimary,
      textMuted: LiteJmPalette.lightTextMuted,
    );
  }

  static ThemeData _build({
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardBg,
    required Color surfaceAlt,
    required Color border,
    required Color textPrimary,
    required Color textMuted,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      fontFamilyFallback: const [
        'HarmonyOS Sans SC',
        'PingFang SC',
        'Microsoft YaHei UI',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
        shape: Border(bottom: BorderSide(color: border, width: 1)),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        hintStyle: TextStyle(color: textMuted, fontSize: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceAlt,
        selectedColor: scheme.primary.withValues(alpha: 0.16),
        side: BorderSide(color: border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        labelStyle: TextStyle(color: textPrimary, fontSize: 12.5),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.primary;
            }
            return surfaceAlt;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.white;
            }
            return textPrimary;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: border)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: surfaceAlt,
        contentTextStyle: TextStyle(color: textPrimary, fontSize: 13.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: border),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBg,
        elevation: 0,
        height: 62,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.primary : textMuted,
            size: 22,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            color: selected ? scheme.primary : textMuted,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: cardBg,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        selectedIconTheme: IconThemeData(color: scheme.primary, size: 22),
        unselectedIconTheme: IconThemeData(color: textMuted, size: 22),
        selectedLabelTextStyle: TextStyle(
          color: scheme.primary,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }
}
