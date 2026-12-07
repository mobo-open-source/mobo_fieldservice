import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:shimmer/shimmer.dart';

import '../../model/task_model.dart';
import 'shimmer_bone.dart';

/// Summary band showing a task's Allocated, Effective, Total and Remaining hours.
/// Used as the task detail screen's bottom bar, or as an inline card when [isEmbedded].
class TaskHoursBottomSheet extends StatelessWidget {
  /// Task whose hour totals are displayed.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;

  /// True when this is placed inline as a card in the landscape left pane
  /// (`task_detail_screen.dart`'s `_buildLandscapeBody`) instead of used as
  /// the Scaffold's `bottomNavigationBar` — the same move the main bottom
  /// nav bar already makes in landscape (off the screen edge, into the
  /// left-side column). A card floating mid-layout wants rounded corners
  /// on every side and no screen-edge safe-area padding, where the real
  /// bottom bar wants the opposite.
  final bool isEmbedded;

  const TaskHoursBottomSheet({
    super.key,
    required this.task,
    required this.isDark,
    this.isEmbedded = false,
  });

  /// Formats decimal hours as "Xh Ym", matching the format used across the
  /// rest of the app's timesheet/duration displays (e.g. TimesheetEntry).
  /// Odoo's own web form shows the same underlying value as "H:MM"
  /// (e.g. 93.6667h -> "93:40") — plain two-decimal hours (e.g. "93.67")
  /// reads as inconsistent with that because a fraction like ".67" isn't
  /// literally minutes, so it looks like a mismatch even though the value
  /// is identical.
  static String _formatHours(double hours) {
    final totalMinutes = (hours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  @override
  /// Builds the four hour rows; the Remaining row is highlighted with the brand colour.
  /// Wraps the result in a [SafeArea] unless [isEmbedded].
  Widget build(BuildContext context) {
    final bg = isDark ? AppColors.cardDark : primaryColor.withAlpha(10);
    final labelColor = isDark ? Colors.white54 : Colors.black;
    final valueColor = isDark ? Colors.white : Colors.black;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Allocated Hours',
                style: TextStyle(
                  color: labelColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                _formatHours(task.allocatedHours),
                style: TextStyle(
                  color: valueColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),

        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Effective Hours',
                style: TextStyle(
                  color: labelColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                _formatHours(task.effectiveHours),
                style: TextStyle(
                  color: valueColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Time Spent',
                style: TextStyle(
                  color: labelColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                _formatHours(task.totalHoursSpent),
                style: TextStyle(
                  color: valueColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: primaryColor,
            borderRadius: isEmbedded
                ? const BorderRadius.vertical(bottom: Radius.circular(14))
                : null,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Remaining Hours',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              Text(
                _formatHours(task.remainingHours),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    final decoratedContent = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: isEmbedded
            ? BorderRadius.circular(14)
            : const BorderRadius.vertical(top: Radius.circular(10)),
        boxShadow: isEmbedded
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.07),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ]
            : const [],
      ),
      child: content,
    );

    if (isEmbedded) return decoratedContent;

    // The real bottom bar sits flush against the screen's own bottom edge,
    // so it still needs to clear the gesture-nav area there.
    return SafeArea(top: false, child: decoratedContent);
  }
}

/// Skeleton counterpart of [TaskHoursBottomSheet] shown while the task loads.
class TaskHoursBottomSheetShimmer extends StatelessWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Whether the skeleton is an inline card (rounded, no safe-area padding) rather than a bottom bar.
  final bool isEmbedded;
  const TaskHoursBottomSheetShimmer({
    super.key,
    required this.isDark,
    this.isEmbedded = false,
  });

  @override
  /// Builds the placeholder rows inside a [Shimmer], matching the real sheet's layout.
  Widget build(BuildContext context) {
    final base = isDark ? AppColors.shimmerBaseDark : const Color(0xFFE8E8EC);
    final highlight = isDark
        ? AppColors.shimmerHighDark
        : AppColors.inputFillLight;
    final bg = isDark ? AppColors.cardDark : Colors.white;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBone(width: 120, height: 14, base: base),
              ShimmerBone(width: 40, height: 14, base: base),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBone(width: 110, height: 14, base: base),
              ShimmerBone(width: 40, height: 14, base: base),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBone(width: 120, height: 14, base: base),
              ShimmerBone(width: 40, height: 14, base: base),
            ],
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: primaryColor.withValues(alpha: 0.3),
            borderRadius: isEmbedded
                ? const BorderRadius.vertical(bottom: Radius.circular(14))
                : null,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: 20,
            vertical: isEmbedded ? 20 : 14,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ShimmerBone(width: 130, height: 16, base: Colors.white24),
              ShimmerBone(width: 40, height: 16, base: Colors.white24),
            ],
          ),
        ),
      ],
    );

    final decorated = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: isEmbedded
            ? BorderRadius.circular(14)
            : BorderRadius.zero,
      ),
      child: content,
    );

    return Shimmer.fromColors(
      baseColor: base,
      highlightColor: highlight,
      child: isEmbedded ? decorated : SafeArea(top: false, child: decorated),
    );
  }
}
