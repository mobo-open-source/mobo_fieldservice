import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../core/const/app_colors.dart';
import '../../../../shared/widgets/cards/stat_tile.dart';
import '../../model/employee_stats_model.dart';

/// Total / this-month logged hours: two [StatTile]s laid out with the same
/// grid as [EmployeeStatsGrid] above them, so all six cards match in size.
class EmployeeHoursRow extends StatelessWidget {
  final EmployeeStats stats;

  const EmployeeHoursRow({super.key, required this.stats});

  /// Formats [h] hours as a compact string such as `2h 5m`, `3h` or `45m`, rounding to the nearest minute.
  static String _fmt(double h) {
    final totalMin = (h * 60).round();
    final hh = totalMin ~/ 60;
    final mm = totalMin % 60;
    if (hh == 0) return '${mm}m';
    if (mm == 0) return '${hh}h';
    return '${hh}h ${mm}m';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return StatGrid(
      children: [
        StatTile(
          value: Text(
            _fmt(stats.totalHours),
            style: StatTile.valueStyle(isDark),
          ),
          label: 'Total Hours',
          description: 'All time logged hours',
          icon: HugeIcons.strokeRoundedClock01,
          color: AppColors.statusBlue,
        ),
        StatTile(
          value: Text(
            _fmt(stats.thisMonthHours),
            style: StatTile.valueStyle(isDark),
          ),
          label: 'This Month',
          description: 'Hours logged this month',
          icon: HugeIcons.strokeRoundedCalendar03,
          color: primaryColor,
        ),
      ],
    );
  }
}
