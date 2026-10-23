import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../tasks/services/task_service.dart';
import '../../model/employee_stats_model.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

class EmployeeStatsGrid extends StatelessWidget {
  final EmployeeStats stats;

  /// Called with the tile's bucket + display title when a tile is tapped.
  /// Omit to render the tiles as non-interactive (e.g. in a shimmer/preview
  /// context).
  final void Function(AssigneeTaskBucket bucket, String title)? onTileTap;

  const EmployeeStatsGrid({super.key, required this.stats, this.onTileTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final items = [

      _Item(
        label: 'Active Tasks',
        description: 'Tasks currently in progress',
        count: stats.activeTasks,
        icon: HugeIcons.strokeRoundedFolder01,
        iconColor: AppColors.statusBlue,
        bgColor: const Color(0xFFEFF6FF),
        darkBgColor: const Color(0xFF1A2535),
        darkIconColor: const Color(0xFF60A5FA),
        bucket: AssigneeTaskBucket.active,
      ),
      _Item(
        label: 'Completed',
        description: 'Tasks finished successfully',
        count: stats.completedTasks,
        icon: HugeIcons.strokeRoundedTaskDone01,
        iconColor: AppColors.taskDone,
        bgColor: const Color(0xFFF0FDF4),
        darkBgColor: const Color(0xFF112318),
        darkIconColor: const Color(0xFF4ADE80),
        bucket: AssigneeTaskBucket.completed,
      ),
      _Item(
        label: 'Assigned Tasks',
        description: 'Total tasks assigned to this user',
        count: stats.assignedTasks,
        icon: HugeIcons.strokeRoundedClipboard,
        iconColor: AppColors.taskPlanned,
        bgColor: const Color(0xFFFFFBEB),
        darkBgColor: const Color(0xFF251E10),
        darkIconColor: const Color(0xFFFBBF24),
        bucket: AssigneeTaskBucket.assigned,
      ),
      _Item(
        label: 'Cancelled',
        description: 'Tasks that were cancelled',
        count: stats.cancelledTasks,
        icon: HugeIcons.strokeRoundedTask01,
        iconColor: AppColors.statusRed,
        bgColor: const Color(0xFFFEF2F2),
        darkBgColor: const Color(0xFF2A1010),
        darkIconColor: const Color(0xFFF87171),
        bucket: AssigneeTaskBucket.cancelled,
      ),
    ];

    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      childAspectRatio: 1.2,
      children: items
          .map((item) => _StatCard(
                item: item,
                isDark: isDark,
                onTap: onTileTap == null
                    ? null
                    : () => onTileTap!(item.bucket, item.label),
              ))
          .toList(),
    );
  }
}

class _Item {
  final String label;
  final String description;
  final int count;
  final List<List<dynamic>> icon;
  final Color iconColor;
  final Color bgColor;
  final Color darkBgColor;
  final Color darkIconColor;
  final AssigneeTaskBucket bucket;

  const _Item({
    required this.label,
    required this.description,
    required this.count,
    required this.icon,
    required this.iconColor,
    required this.bgColor,
    required this.darkBgColor,
    required this.darkIconColor,
    required this.bucket,
  });
}

class _StatCard extends StatelessWidget {
  final _Item item;
  final bool isDark;
  final VoidCallback? onTap;

  const _StatCard({required this.item, required this.isDark, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.elevatedDark : AppColors.dividerLight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${item.count}',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : Colors.black87,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade500,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isDark ? item.darkBgColor : item.bgColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: HugeIcon(
              icon: item.icon,
              size: 24,
              color: isDark ? item.darkIconColor : item.iconColor,
            ),
          ),
        ],
      ),
      ),
    );
  }
}
