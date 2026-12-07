import 'package:flutter/material.dart';

// ignore_for_file: constant_identifier_names

/// Canonical color token system for all mobo apps.
/// Always reference tokens from this class — never write Color(0xFF...) inline.
class AppColors {
  AppColors._();

  // ─── Brand ───────────────────────────────────────────────────────────────
  /// Brand color used for the AppBar, primary buttons, links and selected states.
  static const Color primary          = Color(0xFFC03355);
  /// Pale primary tint used as the background of tag chips and selected pills.
  static const Color primaryTint      = Color(0xFFFCE7EE);
  /// Primary color at roughly 30% opacity, used for chip and tag borders.
  static const Color primaryBorder30  = Color(0x4DC03355);
  /// Darker shade of the brand color.
  static const Color primaryDark      = Color(0xFFA02845);

  // ─── Surfaces — Light ────────────────────────────────────────────────────
  static const Color scaffoldLight    = Color(0xFFFAFAFA);
  static const Color surfaceLight     = Color(0xFFFFFFFF);
  static const Color inputFillLight   = Color(0xFFF2F4F6);

  // ─── Surfaces — Dark ─────────────────────────────────────────────────────
  // Neutral black/grey (matching the Configuration/Profile page's
  // Colors.grey[900]/[850]) — these used to lean visibly blue/navy
  // (e.g. 0xFF1E1E2C), which read as inconsistent with the rest of the
  // app's dark theme.
  static const Color scaffoldDark     = Color(0xFF212121);
  static const Color surfaceDark      = Color(0xFF303030);
  static const Color cardDark         = Color(0xFF303030);
  static const Color inputFillDark    = Color(0xFF2C2C2C);
  static const Color elevatedDark     = Color(0xFF424242);
  static const Color dialogDark       = Color(0xFF1E1E1E);
  static const Color popupDark        = Color(0xFF2C2C2C);
  static const Color searchDark       = Color(0xFF2A2A2A);

  // ─── Text ─────────────────────────────────────────────────────────────────
  static const Color textPrimary      = Color(0xFF101010);
  static const Color textSecondary    = Color(0xFF666666);
  static const Color textHint         = Color(0xFF939BA6);
  static const Color textSubHeading   = Color(0xFF8E94A0);
  static const Color textDarkSub      = Color(0xFF9CA3AF);
  static const Color textOnPrimary    = Color(0xFFFFFFFF);
  static const Color textHintLight    = Color(0xFFC7C8CF);
  static const Color linkColor        = Color(0xFF0095FF);

  // ─── Borders & Dividers ───────────────────────────────────────────────────
  static const Color dividerLight     = Color(0xFFE0E0E0);
  static const Color dividerDark      = Color(0xFF424242);

  // ─── Semantic — Success ───────────────────────────────────────────────────
  static const Color success          = Color(0xFF4CAF50);
  static const Color successTint      = Color(0xFF81C784);
  static const Color successDarkBg    = Color(0xFF2D4A3D);
  static const Color successLightBg   = Color(0xFF4A6B5A);

  // ─── Semantic — Warning ───────────────────────────────────────────────────
  static const Color warning          = Color(0xFFFF9800);
  static const Color warningTint      = Color(0xFFFFB74D);
  static const Color warningDarkBg    = Color(0xFF4A3D2D);
  static const Color warningLightBg   = Color(0xFF6B5A4A);

  // ─── Semantic — Error ─────────────────────────────────────────────────────
  static const Color error            = Color(0xFFF44336);
  static const Color errorTint        = Color(0xFFE57373);
  static const Color errorDestructive = Color(0xFFD32F2F);
  static const Color errorDarkBg      = Color(0xFF4A2D2D);
  static const Color errorLightBg     = Color(0xFF6B4A4A);

  // ─── Semantic — Info ──────────────────────────────────────────────────────
  static const Color info             = Color(0xFF2196F3);
  static const Color infoTint         = Color(0xFF90CAF9);
  static const Color infoDarkBg       = Color(0xFF2D3748);
  static const Color infoLightBg      = Color(0xFF4A5568);

  // ─── Status Badge Colors ──────────────────────────────────────────────────
  static const Color statusGreen      = Color(0xFF00A63E);
  static const Color statusBlue       = Color(0xFF3B82F6);
  static const Color statusOrange     = Color(0xFFF97316);
  static const Color statusRed        = Color(0xFFEF4444);
  static const Color statusTeal       = Color(0xFF14B8A6);
  static const Color statusGrey       = Color(0xFF6B7280);

  // ─── Activity Colors ──────────────────────────────────────────────────────
  static const Color activityPlanned    = Color(0xFF43B75D);
  static const Color activityOverdue    = Color(0xFFDC2626);
  static const Color activityOverdueBg  = Color(0xFFFFEBEB);
  static const Color activityToday      = Color(0xFFD97706);
  static const Color activityTodayBg    = Color(0xFFFFF3CD);

  // ─── Task Stage Colors (fieldservice-specific) ────────────────────────────
  static const Color taskInProgress   = Color(0xFF3B82F6); // blue, as the In Progress pill
  static const Color taskDone         = Color(0xFF22C55E);
  static const Color taskNew          = Color(0xFF3B82F6);
  static const Color taskPlanned      = Color(0xFFF59E0B);
  static const Color taskCancelled    = Color(0xFFEF4444);

  // ─── Shimmer ──────────────────────────────────────────────────────────────
  static const Color shimmerBaseDark  = Color(0xFF2A2A2A);
  static const Color shimmerHighDark  = Color(0xFF3A3A3A);
  static const Color shimmerBaseLight = Color(0xFFE8EEF2);
  static const Color shimmerHighLight = Color(0xFFF7FAFC);

  // ─── Feature-Specific (company_details / dashboard stats) ─────────────────
  static const Color statActive       = Color(0xFF10B981);
  static const Color statOpportunity  = Color(0xFFF59E0B);
  static const Color statMeetings     = Color(0xFF8B5CF6);
  static const Color statCalls        = Color(0xFF06B6D4);
  static const Color statTasks        = Color(0xFF84CC16);
  static const Color gradientStart    = Color(0xFF3B82F6);

  // ─── Legacy static aliases (for any code using AppColors.primaryColor etc.) ─
  static const Color primaryColor            = primary;
  static const Color fillColor               = inputFillLight;
  static const Color backgroundColor         = scaffoldLight;
  static const Color scaffoldBackgroundLight = scaffoldLight;
  static const Color scaffoldBackgroundDark  = scaffoldDark;
  static const Color dialogBackgroundLight   = surfaceLight;
  static const Color dialogBackgroundDark    = dialogDark;
  static const Color popupMenuLight          = surfaceLight;
  static const Color popupMenuDark           = popupDark;

  // ─── Button Disabled ─────────────────────────────────────────────────────
  static const Color buttonDisabledBgLight = Color(0xFF9E9E9E); // grey[400]
  static const Color buttonDisabledBgDark  = Color(0xFF616161); // grey[700]
  static const Color buttonDisabledFg      = Color(0xFFFFFFFF); // white

  // ─── Convenience helpers ──────────────────────────────────────────────────
  /// Returns the scaffold background for the given brightness.
  static Color scaffold(bool isDark)        => isDark ? scaffoldDark   : scaffoldLight;
  /// Returns the card surface color for the given brightness.
  static Color card(bool isDark)            => isDark ? cardDark       : surfaceLight;
  /// Returns the text-field fill color for the given brightness.
  static Color inputFill(bool isDark)       => isDark ? inputFillDark  : inputFillLight;
  /// Returns the divider/hairline color for the given brightness.
  static Color divider(bool isDark)         => isDark ? dividerDark    : dividerLight;
  /// Returns the background of a disabled button for the given brightness.
  static Color buttonDisabledBg(bool isDark) =>
      isDark ? buttonDisabledBgDark : buttonDisabledBgLight;
}

/// Top-level aliases — existing files using bare `primaryColor` / `fillColor`
/// / `backgroundColor` / `whiteColor` / `blackColor` continue to compile.
const Color primaryColor    = AppColors.primary;
final Color whiteColor      = Colors.white;
final Color backgroundColor = AppColors.scaffoldLight;
final Color fillColor       = AppColors.inputFillLight;
final Color blackColor      = Colors.black87;
