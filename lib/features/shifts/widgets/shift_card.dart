import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/badges/corner_timer_badge.dart';
import '../../dashboard/provider/timesheet_provider.dart';
import '../model/shift_model.dart';
import '../pages/shift_detail_screen.dart';
import '../provider/shift_list_provider.dart';
import 'shift_widgets.dart';

/// A shift in the Odoo 20 Shifts list: title, status, project / task,
/// customer, date and resources -- the columns of Odoo's own shift list.
class ShiftCard extends StatelessWidget {
  /// The shift to display.
  final ShiftModel shift;
  /// Whether the dark theme is active (drives card colours).
  final bool isDark;
  const ShiftCard({super.key, required this.shift, required this.isDark});

  /// Wraps the card in a tap target that opens the shift detail screen and
  /// refreshes the list when the detail screen reports a change. A corner
  /// timer badge is overlaid and rebuilt on its own when the shift timer
  /// starts or stops.
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () async {
        final changed = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ShiftDetailScreen(shiftId: shift.id),
          ),
        );
        if (changed != null && context.mounted) {
          context.read<ShiftListProvider>().refresh();
        }
      },
      // Only this card rebuilds when its own timer starts/stops.
      child: Selector<TimesheetProvider, bool>(
        selector: (_, p) => p.isRunningOn(shift.id, shift: true),
        builder: (context, running, _) => Stack(
          children: [
            _card(running),
            Positioned(
              bottom: 0,
              right: 0,
              child: CornerTimerBadge(
                taskId: shift.id,
                cardRadius: 16,
                isShift: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds the card body: title, priority stars, status badge, project / task,
  /// customer, date range and resource chips.
  ///
  /// When [timerRunning] is true extra space is reserved so the corner timer
  /// badge does not overlap the content.
  Widget _card(bool timerRunning) {
    final sub = isDark ? Colors.white60 : Colors.black54;
    final projectLine = [
      if (shift.project != null) shift.project!.name,
      if (shift.task != null) shift.task!.name,
    ].join(' · ');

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
              color: Colors.black.withValues(alpha: 0.05),
              offset: const Offset(0, 6),
              blurRadius: 16,
              spreadRadius: 2,
            ),
        ],
      ),
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  shift.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (shift.priority > 0) ...[
                ShiftPriorityStars(
                  priority: shift.priority,
                  isDark: isDark,
                  size: 16,
                  showEmpty: false,
                ),
                const SizedBox(width: 6),
              ],
              ShiftStatusBadge(state: shift.state),
            ],
          ),
          if (projectLine.isNotEmpty) ...[
            const SizedBox(height: 6),
            _line(HugeIcons.strokeRoundedFolder01, projectLine, sub),
          ],
          if (shift.partner != null) ...[
            const SizedBox(height: 4),
            _line(HugeIcons.strokeRoundedUser, shift.partner!.name, sub),
          ],
          if (shift.dateRange.isNotEmpty) ...[
            const SizedBox(height: 4),
            Padding(
              // Room for the corner timer tab.
              padding: EdgeInsets.only(right: timerRunning ? 70 : 0),
              child: _line(
                HugeIcons.strokeRoundedCalendar03,
                shift.dateRange,
                sub,
              ),
            ),
          ],
          const SizedBox(height: 8),
          ShiftResourceChips(resources: shift.resources, isDark: isDark),
          if (timerRunning) const SizedBox(height: 18),
        ],
      ),
    );
  }

  /// Builds a single-line meta row: a small [icon] followed by an ellipsized
  /// [text], both in [color].
  Widget _line(List<List<dynamic>> icon, String text, Color color) => Row(
    children: [
      HugeIcon(icon: icon, size: 14, color: color),
      const SizedBox(width: 6),
      Expanded(
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 13, color: color),
        ),
      ),
    ],
  );
}
