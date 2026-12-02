import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/badges/task_status_colors.dart';

import '../model/task_model.dart';
import '../pages/task_detail_screen.dart';
import 'package:provider/provider.dart';
import '../provider/task_provider.dart';
import 'package:mobo_feild_service/shared/widgets/badges/corner_timer_badge.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';

/// List card for a single task.
///
/// Shows the name, priority stars, stage badge, customer and scheduled window,
/// with a corner timer badge while a timer is running. Tapping opens the task
/// detail screen and applies any change it returns to [TaskProvider].
class TaskCard extends StatelessWidget {
  final TaskModel task;
  final bool isDark;

  const TaskCard({super.key, required this.task, required this.isDark});

  /// Maps a stage label to its badge colour via [TaskStatusColors].
  Color _stageColor(String stage) => TaskStatusColors.forStage(stage);

  /// Builds the tappable card and overlays the corner timer badge.
  ///
  /// On return from the detail screen, an updated [TaskModel] replaces the item in
  /// memory, while a `true` result triggers a full refresh.
  @override
  Widget build(BuildContext context) {
    // A done task keeps its stage in Odoo; the badge says Done, as Odoo's
    // form does.
    final stageColor = _stageColor(task.statusLabel);

    return GestureDetector(
      onTap: () async {
        final result = await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TaskDetailScreen(task: task)),
        );
        if (result is TaskModel && context.mounted) {
          context.read<TaskProvider>().updateTaskInMemory(result);
        } else if (result == true && context.mounted) {
          context.read<TaskProvider>().refresh();
        }
      },
      // Scoped to just this boolean (not the ticking elapsed duration the
      // badge itself needs) so only this card rebuilds when its timer
      // starts/stops -- never once a second, and never any other card.
      child: Selector<TimesheetProvider, bool>(
        selector: (_, p) => p.isRunningOn(task.id),
        builder: (context, isRunning, _) {
          return Stack(
            children: [
              _buildCard(isDark, stageColor, timerRunning: isRunning),
              // Corner tab flush in the bottom-right corner. It floats over
              // the card's own padding, so nothing is pushed down; the
              // schedule line just leaves room for it (see _buildCard).
              Positioned(
                bottom: 0,
                right: 0,
                child: CornerTimerBadge(taskId: task.id, cardRadius: 16),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Builds the card body; [timerRunning] reserves space on the right of the
  /// schedule line for the corner timer badge.
  Widget _buildCard(bool isDark, Color stageColor, {bool timerRunning = false}) {
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.05),
              offset: const Offset(0, 6),
              blurRadius: 16,
              spreadRadius: 2,
            ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    task.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: primaryColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (task.priority > 0) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(
                      task.priority,
                      (index) => const Icon(
                        Icons.star_rounded,
                        size: 16,
                        color: Color(0xFFFFB800),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                if (task.statusLabel.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: stageColor.withValues(alpha: 0.12),

                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      task.statusLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: stageColor,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            if (task.partnerName.isNotEmpty)
              Text(
                task.partnerName,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            if (task.partnerName.isNotEmpty) const SizedBox(height: 4),
            // Leaves room on the right for the corner timer tab while it shows.
            if (task.scheduledStart.isNotEmpty || task.scheduledEnd.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(right: timerRunning ? 70 : 0),
                child: Text(
                  [
                    if (task.scheduledStart.isNotEmpty) task.scheduledStart,
                    if (task.scheduledEnd.isNotEmpty) task.scheduledEnd,
                  ].join('  →  '),
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              )
            else if (timerRunning)
              const SizedBox(height: 22),
            if (task.scheduledStart.isNotEmpty || task.scheduledEnd.isNotEmpty)
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
