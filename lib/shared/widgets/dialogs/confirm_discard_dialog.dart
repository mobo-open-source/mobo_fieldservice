import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'common_dialog.dart';

/// Confirmation shown when leaving a screen with unsaved changes.
///
/// Pops with `true` to discard (leave) and `false` to stay.
class ConfirmDiscardDialog extends StatelessWidget {
  /// Heading of the dialog.
  final String title;
  /// Explanation shown under the heading.
  final String message;
  /// Label of the button that keeps the user on the screen.
  final String cancelLabel;
  /// Label of the destructive button that discards the changes.
  final String discardLabel;

  const ConfirmDiscardDialog({
    super.key,
    this.title = 'Discard Changes?',
    this.message = 'You have unsaved changes that will be lost. Are you sure you want to discard them?',
    this.cancelLabel = 'Stay',
    this.discardLabel = 'Leave',
  });

  /// Builds a [CommonDialog] with a warning icon, Stay (secondary) and Leave
  /// (destructive primary) buttons.
  @override
  Widget build(BuildContext context) {
    return CommonDialog(
      title: title,
      message: message,
      icon: HugeIcons.strokeRoundedAlert02,
      topIconCentered: true,
      brandSecondary: true,
      secondaryLabel: cancelLabel,
      onSecondary: () => Navigator.pop(context, false),
      primaryLabel: discardLabel,
      destructivePrimary: true,
      onPrimary: () => Navigator.pop(context, true),
    );
  }

  /// Shows the dialog and resolves to `true` to discard, `false` to stay, or `null`
  /// when dismissed.
  static Future<bool?> show(BuildContext context, {
    String title = 'Discard Changes?',
    String message = 'You have unsaved changes that will be lost. Are you sure you want to discard them?',
    String cancelLabel = 'Stay',
    String discardLabel = 'Leave',
  }) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => ConfirmDiscardDialog(
        title: title,
        message: message,
        cancelLabel: cancelLabel,
        discardLabel: discardLabel,
      ),
    );
  }
}
