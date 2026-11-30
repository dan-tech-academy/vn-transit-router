import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// iOS system colours, light and dark.
class Ios {
  static const blue = Color(0xFF007AFF);
  static const blueDark = Color(0xFF0A84FF);
  static const green = Color(0xFF34C759);
  static const orange = Color(0xFFFF9500);
  static const red = Color(0xFFFF3B30);
  static const purple = Color(0xFFAF52DE);
  static const teal = Color(0xFF30B0C7);
  static const grey = Color(0xFF8E8E93);
}

/// Corner radii used across the app.
class Corners {
  static const small = 10.0;
  static const card = 16.0;
  static const sheet = 24.0;
}

const fontFamily = 'BeVietnamPro';

/// Soft shadow for things that float over the map.
const floatShadow = [
  BoxShadow(color: Color(0x26000000), blurRadius: 20, offset: Offset(0, 4)),
];

ThemeData appTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final accent = dark ? Ios.blueDark : Ios.blue;
  final label = dark ? Colors.white : Colors.black;
  final secondary = dark ? const Color(0x99EBEBF5) : const Color(0x993C3C43);
  // Grouped background; sheets and bars are one step lighter, and cards
  // placed on a sheet take the grouped tone again.
  final background = dark ? Colors.black : const Color(0xFFF2F2F7);
  final raised = dark ? const Color(0xFF1C1C1E) : Colors.white;
  final card = dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);
  final fill = dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
  final scheme = ColorScheme(
    brightness: b,
    primary: accent,
    onPrimary: Colors.white,
    primaryContainer: accent.withValues(alpha: dark ? 0.24 : 0.12),
    onPrimaryContainer: accent,
    secondary: accent,
    onSecondary: Colors.white,
    secondaryContainer: fill,
    onSecondaryContainer: label,
    tertiary: Ios.green,
    onTertiary: Colors.white,
    error: Ios.red,
    onError: Colors.white,
    errorContainer: Ios.red.withValues(alpha: 0.14),
    onErrorContainer: Ios.red,
    surface: raised,
    onSurface: label,
    onSurfaceVariant: secondary,
    surfaceContainerLowest: card,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: fill,
    surfaceContainerHighest: fill,
    outline: Ios.grey,
    outlineVariant: dark ? const Color(0xFF48484A) : const Color(0xFFC7C7CC),
    shadow: Colors.black,
    surfaceTint: Colors.transparent,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: fontFamily,
    // iOS behaviour on Android too: slide transitions, swipe back, bounce.
    platform: TargetPlatform.iOS,
    scaffoldBackgroundColor: background,
    splashFactory: NoSplash.splashFactory,
    highlightColor: label.withValues(alpha: 0.06),
    splashColor: Colors.transparent,
    hoverColor: Colors.transparent,
    dividerColor: Colors.transparent,
  );
  final text = base.textTheme;
  TextStyle? w(TextStyle? s, FontWeight weight, [double? spacing]) =>
      s?.copyWith(fontWeight: weight, letterSpacing: spacing ?? 0);
  return base.copyWith(
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: b,
      primaryColor: accent,
      textTheme: CupertinoTextThemeData(
        textStyle: const TextStyle(fontFamily: fontFamily),
        dateTimePickerTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 20,
          color: label,
        ),
        pickerTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 20,
          color: label,
        ),
      ),
    ),
    textTheme: text.copyWith(
      headlineLarge: w(text.headlineLarge, FontWeight.w700, -0.5),
      headlineMedium: w(text.headlineMedium, FontWeight.w700, -0.5),
      headlineSmall: w(text.headlineSmall, FontWeight.w700, -0.3),
      titleLarge: w(text.titleLarge, FontWeight.w700, -0.3),
      titleMedium: w(text.titleMedium, FontWeight.w600),
      titleSmall: w(text.titleSmall, FontWeight.w600),
      bodyLarge: w(text.bodyLarge, FontWeight.w400),
      bodyMedium: w(text.bodyMedium, FontWeight.w400),
      bodySmall: w(text.bodySmall, FontWeight.w400),
      labelLarge: w(text.labelLarge, FontWeight.w600),
      labelMedium: w(text.labelMedium, FontWeight.w500),
      labelSmall: w(text.labelSmall, FontWeight.w500),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: background,
      foregroundColor: label,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: true,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: label,
      ),
      iconTheme: IconThemeData(color: accent),
      actionsIconTheme: IconThemeData(color: accent),
    ),
    cardTheme: CardThemeData(
      color: card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.card),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: fill,
      selectedColor: accent,
      checkmarkColor: Colors.white,
      showCheckmark: false,
      side: BorderSide.none,
      shape: const StadiumBorder(),
      labelStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color: label,
      ),
      secondaryLabelStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.white,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: const TextStyle(
          fontFamily: fontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: accent,
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 16,
        fontWeight: FontWeight.w500,
        color: label,
      ),
      subtitleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        color: secondary,
      ),
    ),
    inputDecorationTheme: const InputDecorationTheme(
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    ),
    dividerTheme: const DividerThemeData(
      color: Colors.transparent,
      thickness: 0,
      space: 0,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: raised,
      elevation: 0,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(Corners.sheet),
        ),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.card),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
  );
}
