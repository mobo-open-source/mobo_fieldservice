import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../dialogs/common_dialog.dart';

Future<bool> showBackDialog(
  BuildContext context, {
  required String title,
  required String subtitle,
  required String leftButtonName,
  required String rightButtonName,
  required VoidCallback function,
}) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => CommonDialog(
          title: title,
          message: subtitle,
          icon: HugeIcons.strokeRoundedHelpCircle,
          topIconCentered: true,
          secondaryLabel: leftButtonName,
          onSecondary: () => Navigator.pop(context, false),
          primaryLabel: rightButtonName,
          onPrimary: function,
        ),
      ) ??
      false;
}
