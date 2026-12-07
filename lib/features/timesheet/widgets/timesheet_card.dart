import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

import '../model/timesheet_entry_model.dart';
import '../pages/timesheet_detail_screen.dart';

/// List card for one [TimesheetEntry]: task, hours badge, project, shift,
/// description and date.
///
/// Tapping opens the detail screen and calls [onChanged] if the entry was
/// edited or deleted there.
class TimesheetCard extends StatelessWidget {
  final TimesheetEntry entry;
  final bool isDark;
  final VoidCallback? onChanged;

  const TimesheetCard({
    super.key,
    required this.entry,
    required this.isDark,
    this.onChanged,
  });

  /// Builds the tappable card; rows without data (project, shift, description)
  /// are omitted.
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        final changed = await TimesheetDetailScreen.push(context, entry);
        if (changed) onChanged?.call();
      },
      child: Container(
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
              // Row 1 — task name + hours badge
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      // The task, else blank -- never a "No Task"
                      // placeholder or the shift's name.
                      entry.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: primaryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      entry.formattedHours,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: primaryColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Row 2 — project name
              if (entry.projectName.isNotEmpty) ...[
                Text(
                  entry.projectName,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              // Odoo 20 — which shift of the task the time was logged
              // on (a task can have several). Not shown without a task.
              if (entry.shiftLine.isNotEmpty) ...[
                Row(
                  children: [
                    Icon(
                      Icons.event_note_outlined,
                      size: 14,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        entry.shiftLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
              ],
              // Row 3 — description
              if (entry.description.isNotEmpty) ...[
                Text(
                  entry.description,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
              ],
              // Row 4 — date
              Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedCalendar03,
                    size: 13,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _formatDate(entry.date),
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Formats a `YYYY-MM-DD` string as e.g. `Feb 3, 2025`; returns [date]
  /// unchanged when it cannot be parsed.
  String _formatDate(String date) {
    final dt = DateTime.tryParse(date);
    if (dt == null) return date;
    const months = [
      '',
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[dt.month]} ${dt.day}, ${dt.year}';
  }
}
