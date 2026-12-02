import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Visual category of a [CustomSnackbar], which selects its icon and colours.
enum SnackbarType { info, success, warning, error }

/// Static helper that shows themed, floating notices (info, success, warning, error).
///
/// Uses the nearest [ScaffoldMessenger] and falls back to a root-overlay card when
/// the messenger is unusable.
class CustomSnackbar {
  /// Shows a notice with the given [title] and [message].
  ///
  /// Replaces any snackbar currently visible. Does nothing if [context] is no longer mounted.
  static void show({
    required BuildContext context,
    required String title,
    required String message,
    SnackbarType type = SnackbarType.info,
    Duration duration = const Duration(seconds: 3),
  }) {
    _showSnackBar(context, title, message, type, duration);
  }

  /// Set once the app's [ScaffoldMessenger] is found to be holding on to a
  /// screen that no longer exists. Flutter then throws from every
  /// `showSnackBar` call ("Looking up a deactivated widget's ancestor is
  /// unsafe") for the rest of the session, so from that point notices go
  /// straight to the overlay below instead of failing again each time.
  ///
  /// This happens when a widget's `dispose()` throws while a screen is being
  /// closed: Flutter abandons the rest of that teardown, leaving the screen's
  /// `Scaffold` registered with the messenger. Whatever threw is reported
  /// separately ("... while finalizing the widget tree") and is the real bug
  /// to fix; this only makes sure the user still sees the message.
  static bool _messengerBroken = false;

  /// Overlay card currently shown by the fallback presentation, if any.
  static OverlayEntry? _overlayEntry;
  /// Timer that auto-dismisses the fallback overlay card after its duration.
  static Timer? _overlayTimer;

  /// Shows the notice as a floating [SnackBar], or via [_showInOverlay] when the messenger is broken.
  ///
  /// A "deactivated widget" [FlutterError] switches permanently to the overlay; any other
  /// error is rethrown.
  static void _showSnackBar(
      BuildContext context,
      String title,
      String message,
      SnackbarType type,
      Duration duration,
      ) {
    if (!context.mounted) {
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = _getColorsForType(type, isDark);

    if (!_messengerBroken) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) {
        return;
      }

      try {
        messenger.clearSnackBars();

        messenger.showSnackBar(
          SnackBar(
            duration: duration,
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.transparent,
            elevation: 0,
            dismissDirection: DismissDirection.horizontal,
            margin: const EdgeInsets.only(
              left: 16,
              right: 16,
              bottom: 10,
            ),
            content: _SnackBarContent(
              title: title,
              message: message,
              isDark: isDark,
              colors: colors,
              onClose: () => messenger.hideCurrentSnackBar(),
            ),
          ),
        );
        return;
      } on FlutterError catch (e) {
        // Anything else (e.g. called during build) is a genuine caller bug
        // and must not be hidden.
        if (!e.toString().contains('deactivated widget')) rethrow;
        _messengerBroken = true;
        // The failed call left its snackbar queued; drop it now so it
        // doesn't animate in later and trip over the same stale screen again.
        try {
          messenger.removeCurrentSnackBar();
        } catch (_) {}
      }
    }

    _showInOverlay(context, title, message, colors, isDark, duration);
  }

  /// Fallback presentation that doesn't depend on any `Scaffold`: a floating
  /// card in the root overlay (so it also sits above dialogs), styled like
  /// the snackbar it stands in for.
  static void _showInOverlay(
      BuildContext context,
      String title,
      String message,
      _SnackbarColors colors,
      bool isDark,
      Duration duration,
      ) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    _dismissOverlay();

    final entry = OverlayEntry(
      builder: (overlayContext) {
        final media = MediaQuery.of(overlayContext);
        return Positioned(
          left: 16,
          right: 16,
          bottom: media.viewInsets.bottom + media.padding.bottom + 10,
          child: Material(
            type: MaterialType.transparency,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 180),
              builder: (_, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: _SnackBarContent(
                title: title,
                message: message,
                isDark: isDark,
                colors: colors,
                onClose: _dismissOverlay,
              ),
            ),
          ),
        );
      },
    );
    _overlayEntry = entry;
    overlay.insert(entry);
    _overlayTimer = Timer(duration, _dismissOverlay);
  }

  /// Removes the fallback overlay card (if any) and cancels its timer.
  static void _dismissOverlay() {
    _overlayTimer?.cancel();
    _overlayTimer = null;
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  /// Clears fallback state between tests.
  @visibleForTesting
  static void debugReset() {
    _messengerBroken = false;
    _dismissOverlay();
  }

  /// Returns the icon and colour set for [type] in the current brightness.
  static _SnackbarColors _getColorsForType(SnackbarType type, bool isDark) {
    switch (type) {
      case SnackbarType.info:
        return _SnackbarColors(
          icon: Icons.info_outline,
          iconColor: Colors.blue[300]!,
          iconBackgroundColor: Colors.blue.withValues(alpha: 0.2),
          backgroundColor:
          isDark ? AppColors.infoDarkBg : AppColors.infoLightBg,
        );
      case SnackbarType.success:
        return _SnackbarColors(
          icon: Icons.check_circle_outline,
          iconColor: Colors.green[300]!,
          iconBackgroundColor: Colors.green.withValues(alpha: 0.2),
          backgroundColor:
          isDark ? AppColors.successDarkBg : AppColors.successLightBg,
        );
      case SnackbarType.warning:
        return _SnackbarColors(
          icon: Icons.warning_outlined,
          iconColor: Colors.orange[300]!,
          iconBackgroundColor: Colors.orange.withValues(alpha: 0.2),
          backgroundColor:
          isDark ? AppColors.warningDarkBg : AppColors.warningLightBg,
        );
      case SnackbarType.error:
        return _SnackbarColors(
          icon: Icons.error_outline,
          iconColor: Colors.red[300]!,
          iconBackgroundColor: Colors.red.withValues(alpha: 0.2),
          backgroundColor:
          isDark ? AppColors.errorDarkBg : AppColors.errorLightBg,
        );
    }
  }

  // ===== Helper methods (UNCHANGED) =====

  /// Shows a success notice with the title "Success" and the default duration.
  static void showSuccess(BuildContext context, String message) {
    show(
      context: context,
      title: 'Success',
      message: message,
      type: SnackbarType.success,
    );
  }

  /// Shows an error notice with the title "Error", displayed for 5 seconds.
  static void showError(BuildContext context, String message) {
    show(
      context: context,
      title: 'Error',
      message: message,
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  /// Shows an informational notice with the title "Info" and the default duration.
  static void showInfo(BuildContext context, String message) {
    show(
      context: context,
      title: 'Info',
      message: message,
      type: SnackbarType.info,
    );
  }

  /// Shows a warning notice with the title "Warning", displayed for 4 seconds.
  static void showWarning(BuildContext context, String message) {
    show(
      context: context,
      title: 'Warning',
      message: message,
      type: SnackbarType.warning,
      duration: const Duration(seconds: 4),
    );
  }

  /// Shows the standard "You are offline" error notice.
  static void showOffline(BuildContext context) {
    show(
      context: context,
      title: 'You are offline',
      message:
      'No internet connection. Please check your Wi-Fi or mobile data.',
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  /// Shows the standard error notice for when the Odoo server cannot be reached.
  static void showServerUnreachable(BuildContext context) {
    show(
      context: context,
      title: 'Server unreachable',
      message:
      'Cannot reach the server. Please verify the server URL and your network connection.',
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }

  /// Shows a "Network Error" notice with a caller-supplied [message], displayed for 5 seconds.
  static void showNetworkError(BuildContext context, String message) {
    show(
      context: context,
      title: 'Network Error',
      message: message,
      type: SnackbarType.error,
      duration: const Duration(seconds: 5),
    );
  }
}

// ===== UI WIDGET =====

/// Card content shared by the snackbar and the overlay fallback: icon, title, message and close button.
class _SnackBarContent extends StatelessWidget {
  /// Bold heading of the notice (single line).
  final String title;
  /// Body text of the notice (up to three lines).
  final String message;
  /// Whether to use the dark-theme text colours.
  final bool isDark;
  /// Icon and background colours for the notice type.
  final _SnackbarColors colors;
  /// Called when the close icon is tapped.
  final VoidCallback onClose;

  const _SnackBarContent({
    required this.title,
    required this.message,
    required this.isDark,
    required this.colors,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.backgroundColor,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.2),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: colors.iconBackgroundColor,
                shape: BoxShape.circle,
              ),
              child: Icon(
                colors.icon,
                size: 16,
                color: colors.iconColor,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    message,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color:
                      isDark ? Colors.grey[300] : Colors.grey[100],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: onClose,
              child: Icon(
                Icons.close,
                size: 16,
                color:
                isDark ? Colors.grey[300] : Colors.grey[100],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Colour and icon set for one [SnackbarType].
class _SnackbarColors {
  /// Icon shown in the leading circle.
  final IconData icon;
  /// Colour of the leading icon.
  final Color iconColor;
  /// Translucent fill behind the leading icon.
  final Color iconBackgroundColor;
  /// Fill colour of the whole notice.
  final Color backgroundColor;

  _SnackbarColors({
    required this.icon,
    required this.iconColor,
    required this.iconBackgroundColor,
    required this.backgroundColor,
  });
}
