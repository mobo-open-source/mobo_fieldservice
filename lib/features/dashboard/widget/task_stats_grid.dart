import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../../shared/widgets/animations/animations.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../features/map/provider/map_provider.dart';
import '../../../features/tasks/model/task_filter.dart';
import '../../../features/tasks/provider/task_provider.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../shifts/model/shift_model.dart';
import '../../shifts/provider/shift_list_provider.dart';
import '../provider/task_stats_provider.dart';
import '../../../core/services/odoo_session_manager.dart';
import 'task_stats_shimmer.dart';
import '../../../shared/widgets/cards/stat_tile.dart';

/// "Task Overview" section of the dashboard: four count tiles and a performance card.
///
/// Reads [TaskStatsProvider]; shows a shimmer while loading and an error card with
/// a retry button when the counts never loaded. Tapping a tile opens the matching
/// filtered task (or shift) list.
class TaskStatsGrid extends StatelessWidget {
  const TaskStatsGrid({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<TaskStatsProvider>(
      builder: (context, provider, _) {
        if ((!provider.isInitialized && provider.isLoading) ||
            provider.isRefreshing) {
          return const TaskStatsShimmer();
        }

        final isDark = Theme.of(context).brightness == Brightness.dark;

        // The counts never loaded: say so, instead of four zeros that look
        // like real numbers.
        if (!provider.isInitialized && provider.error != null) {
          return _StatsError(
            message: provider.error!,
            isDark: isDark,
            onRetry: () {
              OdooSessionManager.recheckServer();
              provider.fetch();
            },
          );
        }

        final s = provider.stats;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Task Overview',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 12),

            StatGrid(
              children: [
                StatTile(
                  label: 'Active',
                  description: 'Currently in progress',
                  value: AnimatedCount(
                    value: s.activeTasks,
                    style: StatTile.valueStyle(isDark),
                  ),
                  icon: HugeIcons.strokeRoundedFolder01,
                  color: AppColors.statusBlue,
                  onTap: () => _navigateToTaskList(
                    context,
                    filters: {TaskFilterBy.myTasks, TaskFilterBy.openTasks},
                  ),
                ),
                StatTile(
                  label: 'Assigned',
                  description: 'Total assigned to you',
                  value: AnimatedCount(
                    value: s.assignedTasks,
                    style: StatTile.valueStyle(isDark),
                  ),
                  icon: HugeIcons.strokeRoundedClipboard,
                  color: AppColors.taskPlanned,
                  onTap: () => _navigateToTaskList(
                    context,
                    filters: {TaskFilterBy.myTasks},
                  ),
                ),
                StatTile(
                  label: 'Completed',
                  description: 'Finished successfully',
                  value: AnimatedCount(
                    value: s.completedTasks,
                    style: StatTile.valueStyle(isDark),
                  ),
                  icon: HugeIcons.strokeRoundedTaskDone01,
                  color: AppColors.taskDone,
                  onTap: () => _navigateToTaskList(
                    context,
                    filters: {TaskFilterBy.myTasks, TaskFilterBy.closedTasks},
                  ),
                ),
                StatTile(
                  label: 'Total',
                  description: 'All company tasks',
                  value: AnimatedCount(
                    value: s.totalTasks,
                    style: StatTile.valueStyle(isDark),
                  ),
                  icon: HugeIcons.strokeRoundedTask01,
                  color: AppColors.primary,
                  onTap: () => _navigateToTaskList(context, filters: {}),
                ),
              ],
            ),

            const SizedBox(height: 16),
            _PerformanceCard(stats: s),
          ],
        );
      },
    );
  }
}

/// The Task Overview when its counts couldn't be loaded.
class _StatsError extends StatelessWidget {
  /// Reason the counts could not be loaded.
  final String message;
  final bool isDark;
  /// Called when the user taps Retry.
  final VoidCallback onRetry;

  const _StatsError({
    required this.message,
    required this.isDark,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Task Overview',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          OutlinedButton(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primary,
              side: const BorderSide(color: AppColors.primary, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Retry',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}

/// Switches to the task list tab with [filters] applied.
///
/// On Odoo 20 the shift list is filtered instead (completed, or not completed, for
/// the user's own shifts). Also refreshes the counts so the tile and the list agree.
void _navigateToTaskList(
  BuildContext context, {
  required Set<TaskFilterBy> filters,
}) {
  if (FsmGateway.isPlanningCached) {
    // Odoo 20: the Task tab lists shifts. Same meaning as the tile's count:
    // Active = not completed, Completed = completed, both "My Shifts".
    final shifts = context.read<ShiftListProvider>();
    shifts.applyFilters(
      mine: filters.contains(TaskFilterBy.myTasks),
      states: filters.contains(TaskFilterBy.closedTasks)
          ? {ShiftState.completed}
          : filters.contains(TaskFilterBy.openTasks)
          ? {ShiftState.draft, ShiftState.scheduled, ShiftState.inProgress}
          : const {},
      groupBy: ShiftGroupBy.none,
    );
  } else {
    context.read<TaskProvider>().setFilters(filters);
  }
  // Re-read the counts with the list the tile opens, so both describe the
  // same moment: back on the Dashboard the tile shows what the list showed.
  context.read<TaskStatsProvider>().refreshIfStale(maxAge: Duration.zero);
  context.read<MapProvider>().setActiveHomeTab(1);
}

/// Card summarising the user's completion rate with a ring and bars for assigned, active and completed tasks.
class _PerformanceCard extends StatelessWidget {
  /// The task counts to summarise (a `TaskStats`).
  final dynamic stats;
  const _PerformanceCard({required this.stats});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final int assigned = stats.assignedTasks as int;
    final int active = stats.activeTasks as int;
    final int completed = stats.completedTasks as int;
    final double completionRate = assigned > 0
        ? (completed / assigned).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.card(isDark),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.bar_chart_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'My Performance',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    'Based on assigned tasks',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? Colors.white38 : AppColors.textHint,
                    ),
                  ),
                ],
              ),
            ],
          ),

          const SizedBox(height: 20),

          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _CompletionRing(rate: completionRate, isDark: isDark),
              const SizedBox(width: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _BarRow(
                      label: 'Assigned',
                      value: assigned,
                      max: assigned > 0 ? assigned : 1,
                      color: AppColors.taskPlanned,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 12),
                    _BarRow(
                      label: 'Active',
                      value: active,
                      max: assigned > 0 ? assigned : 1,
                      color: AppColors.statusBlue,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 12),
                    _BarRow(
                      label: 'Completed',
                      value: completed,
                      max: assigned > 0 ? assigned : 1,
                      color: AppColors.taskDone,
                      isDark: isDark,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Circular gauge showing [rate] (0 to 1) as a percentage labelled "Done".
class _CompletionRing extends StatelessWidget {
  /// Completed fraction between 0 and 1.
  final double rate;
  final bool isDark;
  const _CompletionRing({required this.rate, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 90,
      height: 90,
      child: CustomPaint(
        painter: _RingPainter(rate: rate, isDark: isDark),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${(rate * 100).toInt()}%',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : AppColors.textPrimary,
                  height: 1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Done',
                style: TextStyle(
                  fontSize: 10,
                  color: isDark ? Colors.white38 : AppColors.textHint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Paints the completion ring: a grey track plus a green arc covering [rate] of the circle.
class _RingPainter extends CustomPainter {
  final double rate;
  final bool isDark;
  const _RingPainter({required this.rate, required this.isDark});

  /// Draws the full track circle and, when [rate] is positive, the progress arc starting at the top.
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width / 2) - 8;
    const strokeWidth = 9.0;
    const startAngle = -math.pi / 2;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = AppColors.divider(isDark)
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    if (rate <= 0) return;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      2 * math.pi * rate,
      false,
      Paint()
        ..color = AppColors.taskDone
        ..strokeWidth = strokeWidth
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.rate != rate;
}

/// Labelled horizontal bar showing [value] as a fraction of [max], with an animated fill.
class _BarRow extends StatelessWidget {
  final String label;
  final int value;
  final int max;
  final Color color;
  final bool isDark;

  const _BarRow({
    required this.label,
    required this.value,
    required this.max,
    required this.color,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final fraction = (value / max).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white60 : AppColors.textSecondary,
              ),
            ),
            Text(
              '$value',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        LayoutBuilder(
          builder: (_, constraints) {
            return Stack(
              children: [
                Container(
                  height: 7,
                  width: constraints.maxWidth,
                  decoration: BoxDecoration(
                    color: AppColors.divider(isDark),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 600),
                  curve: Curves.easeOutCubic,
                  height: 7,
                  width: constraints.maxWidth * fraction,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}
