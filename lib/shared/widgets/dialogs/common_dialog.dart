import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../forms/dialog_input_decoration.dart';

/// Common, theme-aware popup dialog used across the app
/// Supports: title, description, optional input field, 1-2 action buttons, and optional leading icon.
class CommonDialog extends StatelessWidget {
  /// Heading of the dialog.
  final String title;
  /// Optional description shown under the title.
  final String? message;
  /// Optional leading icon (HugeIcons data).
  final List<List<dynamic>>? icon;
  /// Whether to show a text field below the message.
  final bool showInput;
  /// Hint text for the input field when [showInput] is true.
  final String? inputHint;
  /// Controller of the input field when [showInput] is true.
  final TextEditingController? controller;
  /// Label of the filled (confirming) button.
  final String primaryLabel;
  /// Called when the primary button is pressed; it must close the dialog itself.
  final VoidCallback onPrimary;
  /// Label of the outlined (cancel) button; the button is only shown together
  /// with [onSecondary].
  final String? secondaryLabel;
  /// Called when the secondary button is pressed.
  final VoidCallback? onSecondary;
  /// Whether the icon and primary action are styled as destructive (red).
  final bool destructivePrimary;
  /// When true, renders the icon at the top center with centered title/message
  /// to match the app's confirmation/discard dialog design.
  final bool topIconCentered;
  /// When true (the default), the secondary button uses the brand colour for its border and
  /// text (instead of the neutral grey outline).
  final bool brandSecondary;
  /// Optional custom body placed between the header and action buttons
  final Widget? body;

  const CommonDialog({
    super.key,
    required this.title,
    this.message,
    this.icon,
    this.showInput = false,
    this.inputHint,
    this.controller,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.destructivePrimary = false,
    this.topIconCentered = false,
    this.brandSecondary = true,
    this.body,
  });

  /// Builds the dialog: header (icon, title, message), optional [body] and input,
  /// then the one- or two-button footer.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.primaryColor;

    final primaryBg =  primary;
    final primaryFg = Colors.white;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (topIconCentered) ...[
              if (icon != null) ...[
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: (destructivePrimary ? AppColors.statusRed : primary)
                          .withOpacity(0.10),
                      shape: BoxShape.circle,
                    ),
                    child: HugeIcon(
                      icon: icon!,
                      size: 34,
                      color: destructivePrimary ? AppColors.statusRed : primary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              if (message != null && message!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: isDark ? Colors.grey[300] : Colors.grey[700],
                  ),
                ),
              ],
            ] else ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (destructivePrimary ? Colors.red : primary).withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: (destructivePrimary ? Colors.red : primary).withOpacity(0.2),
                        ),
                      ),
                      child: HugeIcon(
                       icon:  icon!,
                        size: 20,
                        color: destructivePrimary ? Colors.red : primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
              if (message != null && message!.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  message!,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.35,
                    color: isDark ? Colors.grey[300] : Colors.grey[700],
                  ),
                ),
              ],
            ],
            if (body != null) ...[
              const SizedBox(height: 12),
              body!,
            ],
            if (showInput) ...[
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                autofocus: true,
                decoration: dialogInputDecoration(
                  isDark: isDark,
                  hintText: inputHint ?? 'Placeholder',
                  focusedBorderColor: primary,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                if (secondaryLabel != null && onSecondary != null) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onSecondary,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        side: brandSecondary
                            ? BorderSide(color: primary, width: 1.5)
                            : BorderSide(
                                color: isDark ? Colors.grey[600]! : Colors.grey[300]!,
                              ),
                        backgroundColor: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        textStyle: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      child: Text(
                        secondaryLabel!,
                        style: TextStyle(
                          color: brandSecondary
                              ? primary
                              : (isDark ? Colors.grey[300] : Colors.black87),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: ElevatedButton(
                    onPressed: onPrimary,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primaryBg,
                      foregroundColor: primaryFg,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      textStyle: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    child: Text(primaryLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Helpers
  ///
  /// Shows a confirm / cancel dialog; resolves to `true` on confirm, `false` on
  /// cancel and `null` when dismissed.
  static Future<bool?> confirm(
    BuildContext context, {
    required String title,
    String? message,
    String confirmText = 'Confirm',
    String cancelText = 'Cancel',
    bool destructive = false,
        List<List<dynamic>>? icon,
    /// Centre the title and message (and the [icon], if any, above them).
    bool centered = false,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: title,
        message: message,
        icon: icon,
        primaryLabel: confirmText,
        onPrimary: () => Navigator.of(ctx).pop(true),
        secondaryLabel: cancelText,
        onSecondary: () => Navigator.of(ctx).pop(false),
        destructivePrimary: destructive,
        topIconCentered: centered,
      ),
    );
  }

  /// Shows a dialog with a text field; resolves to the trimmed text on confirm,
  /// `null` on cancel or when dismissed.
  static Future<String?> prompt(
    BuildContext context, {
    required String title,
    String? message,
    String placeholder = 'Enter value',
    String confirmText = 'Confirm',
    String cancelText = 'Cancel',
        List<List<dynamic>>? icon,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: title,
        message: message,
        icon: icon,
        showInput: true,
        controller: controller,
        inputHint: placeholder,
        primaryLabel: confirmText,
        onPrimary: () => Navigator.of(ctx).pop(controller.text.trim()),
        secondaryLabel: cancelText,
        onSecondary: () => Navigator.of(ctx).pop(null),
      ),
    );
  }
}
