import 'package:material_ui/material_ui.dart';

abstract final class YtColors {
  static const Color red = Color(0xFFFF0000);
  static const Color darkBg = Color(0xFF0F0F0F);
  static const Color darkSurface = Color(0xFF181818);
  static const Color darkElevated = Color(0xFF212121);
  static const Color darkChip = Color(0xFF272727);
  static const Color darkText = Color(0xFFF1F1F1);
  static const Color darkMuted = Color(0xFFAAAAAA);

  static const Color lightBg = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF8F8F8);
  static const Color lightChip = Color(0xFFF2F2F2);
  static const Color lightText = Color(0xFF0F0F0F);
  static const Color lightMuted = Color(0xFF606060);
}

ThemeData buildDarkTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: YtColors.red,
    brightness: Brightness.dark,
    primary: YtColors.red,
    surface: YtColors.darkBg,
  ).copyWith(
    surface: YtColors.darkBg,
    surfaceContainer: YtColors.darkSurface,
    surfaceContainerHigh: YtColors.darkElevated,
    surfaceContainerHighest: YtColors.darkChip,
    onSurface: YtColors.darkText,
    onSurfaceVariant: YtColors.darkMuted,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: YtColors.darkBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: YtColors.darkBg,
      foregroundColor: YtColors.darkText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: const Color(0xFF2A2A2A),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: YtColors.darkElevated,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: YtColors.darkChip,
      contentTextStyle: TextStyle(color: YtColors.darkText),
      behavior: SnackBarBehavior.floating,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: YtColors.red,
      inactiveTrackColor: Color(0x4DFFFFFF),
      thumbColor: YtColors.red,
      overlayColor: Color(0x33FF0000),
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: YtColors.darkBg,
      surfaceTintColor: Colors.transparent,
      indicatorColor: Color(0xFF272727),
      height: 60,
    ),
  );
}

ThemeData buildLightTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: YtColors.red,
    brightness: Brightness.light,
    primary: YtColors.red,
    surface: YtColors.lightBg,
  ).copyWith(
    surface: YtColors.lightBg,
    surfaceContainer: YtColors.lightSurface,
    surfaceContainerHigh: YtColors.lightChip,
    surfaceContainerHighest: const Color(0xFFE5E5E5),
    onSurface: YtColors.lightText,
    onSurfaceVariant: YtColors.lightMuted,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: YtColors.lightBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: YtColors.lightBg,
      foregroundColor: YtColors.lightText,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    dividerColor: const Color(0xFFE5E5E5),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: YtColors.lightBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: YtColors.red,
      inactiveTrackColor: Color(0x33000000),
      thumbColor: YtColors.red,
      overlayColor: Color(0x33FF0000),
      trackHeight: 3,
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
    ),
    navigationBarTheme: const NavigationBarThemeData(
      backgroundColor: YtColors.lightBg,
      surfaceTintColor: Colors.transparent,
      indicatorColor: YtColors.lightChip,
      height: 60,
    ),
  );
}
