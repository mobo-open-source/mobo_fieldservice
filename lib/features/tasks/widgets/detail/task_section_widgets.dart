import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Shared empty-state card for the Timesheet / Subtasks / Products tabs —
/// a plain icon in a grey rounded box (no Lottie) so all three tabs read as
/// one consistent pattern and stay the same size when switching between them.
class TaskEmptyCard extends StatelessWidget {
  static const double height = 200;

  final List<List<dynamic>> icon;
  final String title;
  final String? subtitle;
  final bool isDark;

  const TaskEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final boxColor = isDark ? AppColors.elevatedDark : const Color(0xFFF3F4F6);
    final iconColor = isDark ? Colors.grey[600]! : Colors.grey[400]!;
    final textColor = isDark ? Colors.grey[500]! : Colors.grey[600]!;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Container(
        width: double.infinity,
        height: height,
        decoration: BoxDecoration(
          color: boxColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            HugeIcon(icon: icon, size: 44, color: iconColor),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: textColor),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared "Add X" header for the Timesheet / Subtasks / Products tabs.
///
/// Full-width when the section is empty (so the primary action stays
/// obvious), then shrinks into a compact pill next to the section title in
/// the top-right corner once at least one item exists — the list itself is
/// the primary content at that point, not the add action.
class TaskAddHeader extends StatelessWidget {
  final String title;
  final int itemCount;
  final String addLabel;
  final VoidCallback onAdd;
  final bool isDark;
  /// False hides the add affordance entirely (both the empty-state button
  /// and the non-empty "Add" link), leaving just the title -- for sections
  /// where adding isn't available at all right now (e.g. the Timesheet tab
  /// when the module isn't installed / configured on the server).
  final bool showAddButton;

  const TaskAddHeader({
    super.key,
    required this.title,
    required this.itemCount,
    required this.addLabel,
    required this.onAdd,
    required this.isDark,
    this.showAddButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final isEmpty = itemCount == 0;

    if (!showAddButton) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Text(
          isEmpty ? title : '$title ($itemCount)',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: isEmpty
          ? SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 18),
                label: Text(addLabel),
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      isDark ? AppColors.elevatedDark : const Color(0xFFF3F4F6),
                  foregroundColor:
                      isDark ? Colors.grey[500] : Colors.grey[700],
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    '$title ($itemCount)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: primaryColor,
                    side: BorderSide(color: primaryColor.withValues(alpha: 0.6)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
    );
  }
}
