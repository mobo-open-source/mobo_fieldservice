import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// List row for a settings / profile action: leading icon, [title], optional
/// [subtitle] and a trailing chevron (or [trailing]).
///
/// When [destructive] the title and icon use the error colour; [iconColor]
/// overrides the icon colour.
class ActionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<List<dynamic>> icon;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool destructive;
  final Color? iconColor;

  const ActionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.onTap,
    this.trailing,
    this.destructive = false,
    this.iconColor,
  });

  /// Builds the [ListTile] with theme-aware colours.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color titleColor = destructive
        ? AppColors.errorDestructive
        : (isDark ? Colors.white : Colors.black87);
    final Color iconColor = this.iconColor ??
        (destructive
            ? AppColors.errorDestructive
            : (isDark ? Colors.grey[400]! : Colors.black));

    return ListTile(
      leading: SizedBox(
        width: 36,
        height: 36,
        child: Center(child: HugeIcon(icon: icon, color: iconColor, size: 20)),
      ),
      title: Text(
        title,
        style: TextStyle(
          color: titleColor,
          fontWeight: destructive ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      subtitle: subtitle.isNotEmpty
          ? Text(
              subtitle,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            )
          : null,
      trailing: trailing ??
          HugeIcon(
            icon: HugeIcons.strokeRoundedArrowRight01,
            color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
            size: 18,
          ),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
