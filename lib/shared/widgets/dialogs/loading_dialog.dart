import 'package:flutter/material.dart';
import '../loaders/loading_widget.dart';

/// Reusable loading dialog
///
/// Static helpers to show and dismiss a modal loading popup.
class LoadingDialog {
  /// [indicator], [cardColor], [borderRadius], [padding], [messageStyle] and
  /// [subtitle] let a caller preserve its own pre-existing look (spinner
  /// style, card tint, spacing) while still sharing this dialog's
  /// show/dismiss plumbing — they default to this dialog's own standard
  /// appearance, unchanged for every other caller.
  ///
  /// Shows a non-dismissible loading dialog with an optional [message] and
  /// [subtitle].
  ///
  /// Back navigation is blocked until [hide] is called.
  static void show(
    BuildContext context, {
    String? message,
    String? subtitle,
    Widget? indicator,
    Color? cardColor,
    double borderRadius = 14,
    EdgeInsetsGeometry padding = const EdgeInsets.symmetric(
      horizontal: 24,
      vertical: 22,
    ),
    TextStyle? messageStyle,
    TextStyle? subtitleStyle,
    Color? barrierColor,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.2),
      builder: (ctx) => PopScope(
        canPop: false,
        child: Center(
          child: IntrinsicWidth(
            child: Card(
              color: cardColor ?? (isDark ? const Color(0xFF1E1E1E) : Colors.white),
              elevation: 8,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(borderRadius)),
              child: Padding(
                padding: padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    indicator ??
                        LoadingWidget(
                          color: theme.primaryColor,
                          size: 48,
                          variant: LoadingVariant.staggeredDots,
                        ),
                    if (message != null && message.trim().isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: messageStyle ??
                            TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: isDark ? Colors.grey[300] : Colors.black87,
                            ),
                      ),
                    ],
                    if (subtitle != null && subtitle.trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        subtitle,
                        textAlign: TextAlign.center,
                        style: subtitleStyle ??
                            TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.grey[400] : Colors.grey[600],
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Closes the loading dialog (or whatever route is on top) if one can be popped.
  static void hide(BuildContext context) {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    }
  }
}
