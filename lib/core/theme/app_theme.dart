import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Central light and dark [ThemeData] definitions for the app.
///
/// Both themes share the Manrope font, flat (zero elevation) buttons and app bars,
/// 12px rounded cards and inputs, and the brand colors from [AppColors].
class AppTheme {
  AppTheme._();

  // ─── Light Theme ─────────────────────────────────────────────────────────
  /// Light [ThemeData] used when the app is not in dark mode.
  static ThemeData lightTheme = ThemeData(
    brightness: Brightness.light,
    primaryColor: AppColors.primary,
    fontFamily: GoogleFonts.manrope().fontFamily,
    scaffoldBackgroundColor: AppColors.scaffoldLight,
    // Smooth, consistent page transitions for every MaterialPageRoute:
    // fade-forwards on Android, the native slide on iOS.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),


    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      brightness: Brightness.light,
      primary: AppColors.primary,
      secondary: AppColors.primaryTint,
      surface: AppColors.surfaceLight,
      error: AppColors.error,
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.scaffoldLight,
      surfaceTintColor: AppColors.scaffoldLight,
      foregroundColor: AppColors.textPrimary,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: GoogleFonts.manrope().fontFamily,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
      ),
    ),

    cardTheme: const CardThemeData(
      color: AppColors.surfaceLight,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        side: BorderSide(color: AppColors.dividerLight),
      ),
    ),

    dividerTheme: const DividerThemeData(
      color: AppColors.dividerLight,
      thickness: 1,
      space: 1,
    ),

    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textOnPrimary,
        disabledBackgroundColor: AppColors.buttonDisabledBgLight,
        disabledForegroundColor: AppColors.buttonDisabledFg,
        elevation: 0,
        textStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontWeight: FontWeight.w700,
          fontSize: 16,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        padding: const EdgeInsets.all(13),
      ),
    ),

    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primary,
        textStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputFillLight,
      hintStyle: const TextStyle(color: AppColors.textHint, fontSize: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.dividerLight),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.dividerLight),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error, width: 1.5),
      ),
    ),

    textTheme: _buildTextTheme(AppColors.textPrimary, AppColors.textSecondary),
    iconTheme: const IconThemeData(color: AppColors.textSecondary),
    primaryIconTheme: const IconThemeData(color: AppColors.primary),
  );

  // ─── Dark Theme ──────────────────────────────────────────────────────────
  /// Dark [ThemeData] used when dark mode is enabled; mirrors [lightTheme] with dark surface colors.
  static ThemeData darkTheme = ThemeData(
    brightness: Brightness.dark,
    primaryColor: AppColors.primary,
    fontFamily: GoogleFonts.manrope().fontFamily,
    scaffoldBackgroundColor: AppColors.scaffoldDark,
    // Smooth, consistent page transitions for every MaterialPageRoute:
    // fade-forwards on Android, the native slide on iOS.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),


    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      brightness: Brightness.dark,
      primary: AppColors.primary,
      secondary: AppColors.primaryTint,
      surface: AppColors.surfaceDark,
      error: AppColors.error,
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: AppColors.scaffoldDark,
      surfaceTintColor: AppColors.scaffoldDark,
      foregroundColor: Colors.white,
      elevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: GoogleFonts.manrope().fontFamily,
        fontSize: 18,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    ),

    cardTheme: const CardThemeData(
      color: AppColors.cardDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
        side: BorderSide(color: AppColors.dividerDark),
      ),
    ),

    dividerTheme: const DividerThemeData(
      color: AppColors.dividerDark,
      thickness: 1,
      space: 1,
    ),

    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.textOnPrimary,
        disabledBackgroundColor: AppColors.buttonDisabledBgDark,
        disabledForegroundColor: AppColors.buttonDisabledFg,
        elevation: 0,
        textStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontWeight: FontWeight.w700,
          fontSize: 16,
        ),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
        padding: const EdgeInsets.all(13),
      ),
    ),

    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.primary,
        textStyle: TextStyle(
          fontFamily: GoogleFonts.manrope().fontFamily,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),

    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.inputFillDark,
      hintStyle: const TextStyle(color: AppColors.textHint, fontSize: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.dividerDark),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.dividerDark),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.error, width: 1.5),
      ),
    ),

    textTheme: _buildTextTheme(Colors.white, AppColors.textDarkSub),
    iconTheme: const IconThemeData(color: AppColors.textDarkSub),
    primaryIconTheme: const IconThemeData(color: AppColors.primary),
  );

  // ─── Typography ───────────────────────────────────────────────────────────
  /// Builds the shared [TextTheme] using Manrope.
  ///
  /// [bodyColor] is applied to display, headline, title and primary body styles;
  /// [mutedColor] to the small body and label styles that act as secondary text.
  static TextTheme _buildTextTheme(Color bodyColor, Color mutedColor) {
    final f = GoogleFonts.manrope().fontFamily;
    return TextTheme(
      displayLarge  : TextStyle(fontFamily: f, fontSize: 32, fontWeight: FontWeight.w800, color: bodyColor),
      displayMedium : TextStyle(fontFamily: f, fontSize: 28, fontWeight: FontWeight.w800, color: bodyColor),
      headlineLarge : TextStyle(fontFamily: f, fontSize: 25, fontWeight: FontWeight.w700, color: bodyColor),
      headlineMedium: TextStyle(fontFamily: f, fontSize: 22, fontWeight: FontWeight.w700, color: bodyColor),
      headlineSmall : TextStyle(fontFamily: f, fontSize: 20, fontWeight: FontWeight.w700, color: bodyColor),
      titleLarge    : TextStyle(fontFamily: f, fontSize: 18, fontWeight: FontWeight.w700, color: bodyColor),
      titleMedium   : TextStyle(fontFamily: f, fontSize: 16, fontWeight: FontWeight.w600, color: bodyColor),
      titleSmall    : TextStyle(fontFamily: f, fontSize: 15, fontWeight: FontWeight.w600, color: bodyColor),
      bodyLarge     : TextStyle(fontFamily: f, fontSize: 14, fontWeight: FontWeight.w500, color: bodyColor),
      bodyMedium    : TextStyle(fontFamily: f, fontSize: 14, fontWeight: FontWeight.w400, color: bodyColor),
      bodySmall     : TextStyle(fontFamily: f, fontSize: 13, fontWeight: FontWeight.w400, color: mutedColor),
      labelLarge    : TextStyle(fontFamily: f, fontSize: 12, fontWeight: FontWeight.w600, color: bodyColor),
      labelMedium   : TextStyle(fontFamily: f, fontSize: 11, fontWeight: FontWeight.w600, color: mutedColor),
      labelSmall    : TextStyle(fontFamily: f, fontSize: 10, fontWeight: FontWeight.w600, color: mutedColor),
    );
  }
}
