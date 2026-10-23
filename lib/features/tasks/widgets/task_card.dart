import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/badges/task_status_colors.dart';

import '../model/task_model.dart';
import '../pages/task_detail_screen.dart';
import 'package:provider/provider.dart';
import '../provider/task_provider.dart';
import 'package:mobo_feild_service/shared/widgets/badges/corner_timer_badge.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';

class TaskCard extends StatelessWidget {
  final TaskModel task;
  final bool isDark;

  const TaskCard({super.key, required this.task, required this.isDark});

  Color _stageColor(String stage) => TaskStatusColors.forStage(stage);

  @override
  Widget build(BuildContext context) {
    final stageColor = _stageColor(task.stageName);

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
      // badge itself needs) so this only rebuilds the one card when its
      // timer actually starts/stops — never once a second, and never any
      // other card in the list.
      child: Selector<TimesheetProvider, bool>(
        selector: (_, p) => p.isTimerRunning && p.activeTaskId == task.id,
        builder: (context, isRunning, _) {
          return Stack(
            children: [
              // The corner ribbon sits flush in the top-right corner, which
              // is also where the title row's priority stars and stage
              // chip normally land — pushing the card's own content down
              // while the ribbon shows keeps the two from overlapping
              // instead of the chip disappearing behind the ribbon.
              _buildCard(
                isDark,
                stageColor,
                extraTopPadding: isRunning ? 30 : 0,
              ),
              Positioned(
                top: 0,
                right: 0,
                child: CornerTimerBadge(taskId: task.id, cardRadius: 16),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCard(
    bool isDark,
    Color stageColor, {
    double extraTopPadding = 0,
  }) {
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
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.fromLTRB(16, 16 + extraTopPadding, 12, 16),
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
                if (task.stageName.isNotEmpty)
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
                      task.stageName,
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
            if (task.scheduledStart.isNotEmpty || task.scheduledEnd.isNotEmpty)
              Text(
                [
                  if (task.scheduledStart.isNotEmpty) task.scheduledStart,
                  if (task.scheduledEnd.isNotEmpty) task.scheduledEnd,
                ].join('  →  '),
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            if (task.scheduledStart.isNotEmpty || task.scheduledEnd.isNotEmpty)
              const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}
