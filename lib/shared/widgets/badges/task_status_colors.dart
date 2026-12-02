import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Centralized task/stage color mapping for the fieldservice app.
/// Previously duplicated in task_detail_screen, edit_task_screen,
/// create_task_screen, task_card, and dashboard_task_tabs.
class TaskStatusColors {
  TaskStatusColors._();

  /// Returns the accent color for a given stage name string.
  static Color forStage(String stage) {
    final s = stage.toLowerCase();
    if (s.contains('progress') || s.contains('ongoing')) return AppColors.taskInProgress;
    if (s.contains('done') || s.contains('complete')) return AppColors.taskDone;
    if (s.contains('approve')) return AppColors.taskDone;
    if (s.contains('cancel')) return AppColors.taskCancelled;
    if (s.contains('plan')) return AppColors.taskPlanned;
    if (s.contains('new')) return AppColors.taskNew;
    return AppColors.primary;
  }

  /// Returns background color at 12% opacity — matches PDF §05 badge spec.
  static Color bgForStage(String stage) =>
      forStage(stage).withValues(alpha: 0.12);

  /// Builds a status badge Widget matching the PDF §05 spec:
  /// radius 18, bg 12% opacity, 11sp w600.
  ///
  /// Builds a status pill for [stage] with a coloured dot, using the colour from
  /// [forStage]; [fontSize] sets the text size.
  static Widget buildBadge(String stage, {double fontSize = 11}) {
    final color = forStage(stage);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            stage,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
