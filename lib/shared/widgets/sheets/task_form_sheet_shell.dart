import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Chrome shared by the task-detail "add/edit in a bottom sheet" forms
/// (subtask, timesheet entry, product line) — keyboard-avoiding padding,
/// rounded-top card, drag handle, and a title row with a circular close
/// button. Only the shell was duplicated across the three; the actual form
/// fields differ per feature and stay with each caller as [child].
class TaskFormSheetShell extends StatelessWidget {
  /// Whether to render with the dark-theme colours.
  final bool isDark;
  /// Title shown in the header row.
  final String title;
  /// Optional single-line caption shown under the title.
  final String? subtitle;
  /// The form content shown below the header.
  final Widget child;

  /// The three original call sites differed slightly in a few exact
  /// values (handle-bar color, title color, close-icon color, spacing
  /// after the title row). These default to the two-out-of-three-sites
  /// convention; the odd one out passes its own value so no site's
  /// appearance changes by switching to this shared shell.
  final Color? handleLightColor;
  final Color? titleColor;
  final Color? closeIconColor;
  final double spacingAfterTitleRow;
  final double topPadding;

  /// False drops the grey circle behind the close icon (icon only).
  final bool filledCloseButton;

  /// Creates the shell; the optional style overrides default to the common convention.
  const TaskFormSheetShell({
    super.key,
    required this.isDark,
    required this.title,
    this.subtitle,
    required this.child,
    this.handleLightColor,
    this.titleColor,
    this.closeIconColor,
    this.spacingAfterTitleRow = 20,
    this.topPadding = 16,
    this.filledCloseButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? AppColors.cardDark : Colors.white;
    final titleStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      color: titleColor ?? (isDark ? Colors.white : Colors.black87),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, topPadding, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white24
                          : (handleLightColor ?? Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: subtitle == null
                          ? Text(title, style: titleStyle)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title, style: titleStyle),
                                Text(
                                  subtitle!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark ? Colors.white38 : Colors.black38,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                    ),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: filledCloseButton
                              ? (isDark ? Colors.white12 : Colors.grey.shade100)
                              : Colors.transparent,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: closeIconColor,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: spacingAfterTitleRow),
                child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
