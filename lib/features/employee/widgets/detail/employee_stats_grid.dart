import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../tasks/services/task_service.dart';
import '../../model/employee_stats_model.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../../../shared/widgets/cards/stat_tile.dart';

/// Grid of task-count tiles (active, completed, assigned, cancelled) for an employee.
///
/// Each tile is tappable when [onTileTap] is provided.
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
        bucket: AssigneeTaskBucket.active,
      ),
      _Item(
        label: 'Completed',
        description: 'Tasks finished successfully',
        count: stats.completedTasks,
        icon: HugeIcons.strokeRoundedTaskDone01,
        iconColor: AppColors.taskDone,
        bucket: AssigneeTaskBucket.completed,
      ),
      _Item(
        label: 'Assigned Tasks',
        description: 'Total tasks assigned to this user',
        count: stats.assignedTasks,
        icon: HugeIcons.strokeRoundedClipboard,
        iconColor: AppColors.taskPlanned,
        bucket: AssigneeTaskBucket.assigned,
      ),
      _Item(
        label: 'Cancelled',
        description: 'Tasks that were cancelled',
        count: stats.cancelledTasks,
        icon: HugeIcons.strokeRoundedTask01,
        iconColor: AppColors.statusRed,
        bucket: AssigneeTaskBucket.cancelled,
      ),
    ];

    return StatGrid(
      children: items
          .map(
            (item) => StatTile(
              value: Text('${item.count}', style: StatTile.valueStyle(isDark)),
              label: item.label,
              description: item.description,
              icon: item.icon,
              color: item.iconColor,
              onTap: onTileTap == null
                  ? null
                  : () => onTileTap!(item.bucket, item.label),
            ),
          )
          .toList(),
    );
  }
}

/// Display data for one tile of [EmployeeStatsGrid], including the task bucket it opens.
class _Item {
  final String label;
  final String description;
  final int count;
  final List<List<dynamic>> icon;
  final Color iconColor;
  final AssigneeTaskBucket bucket;

  const _Item({
    required this.label,
    required this.description,
    required this.count,
    required this.icon,
    required this.iconColor,
    required this.bucket,
  });
}
