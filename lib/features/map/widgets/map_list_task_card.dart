import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../dashboard/model/dashboard_task_model.dart';
import '../../tasks/pages/task_detail_screen.dart';
import '../../tasks/services/task_service.dart';
import 'map_shared_widgets.dart';

// ── List-view task card ───────────────────────────────────────────────────────

/// Card for one task in the map screen's list mode.
///
/// Shows the title, priority stars, stage badge, customer, deadline (highlighted
/// when overdue), schedule and address, plus "Show on Map" and open-task actions.
class MapListTaskCard extends StatefulWidget {
  /// Task shown by the card.
  final DashboardTask task;
  /// Whether the dark theme is active.
  final bool isDark;
  /// Called when "Show on Map" is tapped, so the parent can switch to the map and focus this task.
  final VoidCallback onLocate;

  const MapListTaskCard({
    super.key,
    required this.task,
    required this.isDark,
    required this.onLocate,
  });

  @override
  State<MapListTaskCard> createState() => _MapListTaskCardState();
}

/// State for [MapListTaskCard]; tracks whether the full task is being fetched.
class _MapListTaskCardState extends State<MapListTaskCard> {
  /// True while the full task is being fetched, which shows a loading state on the open button.
  bool _navLoading = false;

  /// Fetches the full task by id and opens its detail screen.
  ///
  /// Ignored while a fetch is already running; does nothing if the task could not
  /// be loaded.
  Future<void> _openTask() async {
    if (_navLoading) return;
    setState(() => _navLoading = true);
    final task = await TaskService().fetchTaskById(widget.task.id);
    if (!mounted) return;
    setState(() => _navLoading = false);
    if (task != null) {
      Navigator.push(
          context, MaterialPageRoute(builder: (_) => TaskDetailScreen(task: task)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final task   = widget.task;
    final isDark = widget.isDark;
    final color  = stageColor(task.statusLabel);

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
            const BoxShadow(
              color: Color(0x0D000000),
              offset: Offset(0, 6),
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
            // ── Title row ──────────────────────────────────────────────────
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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                if (task.priority > 0) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(
                      task.priority,
                      (i) => const Icon(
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
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      task.statusLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                  ),
              ],
            ),

            const SizedBox(height: 8),

            // ── Info rows ──────────────────────────────────────────────────
            if (task.partnerName.isNotEmpty)
              MapInfoRow(
                icon: (size, color) => Icon(Icons.person_outline_rounded, size: size, color: color),
                text: task.partnerName,
                isDark: isDark,
              ),
            if (task.deadline.isNotEmpty) ...[
              const SizedBox(height: 4),
              MapInfoRow(
                icon: (size, color) => HugeIcon(icon: HugeIcons.strokeRoundedCalendar03, size: size, color: color),
                text: task.deadline,
                isDark: isDark,
                textColor: isOverdue(task.deadline) ? AppColors.statusRed : null,
              ),
            ],
            if (task.scheduledStart.isNotEmpty) ...[
              const SizedBox(height: 4),
              MapInfoRow(
                icon: (size, color) => Icon(Icons.access_time_rounded, size: size, color: color),
                text: task.scheduledStart +
                    (task.scheduledEnd.isNotEmpty
                        ? '  →  ${task.scheduledEnd}'
                        : ''),
                isDark: isDark,
              ),
            ],
            if (task.partnerAddress.isNotEmpty) ...[
              const SizedBox(height: 4),
              MapInfoRow(
                icon: (size, color) => Icon(Icons.location_on_outlined, size: size, color: color),
                text: task.partnerAddress,
                isDark: isDark,
                maxLines: 2,
              ),
            ],

            const SizedBox(height: 14),

            // ── Action buttons ─────────────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onLocate,
                    icon: const Icon(Icons.map_outlined, size: 15),
                    label: const Text('Show on Map'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: primaryColor,
                      side: const BorderSide(color: primaryColor, width: 1.5),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      textStyle: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MapOpenTaskButton(
                    onTap: _openTask,
                    loading: _navLoading,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
