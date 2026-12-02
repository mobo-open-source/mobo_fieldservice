import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../model/task_model.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Matches the "Xh Ym" duration format already used everywhere else this
/// app shows a task's hours (the Allocated/Effective/Remaining band,
/// Create/Edit Task, the Timesheet tab) — this tab was the one place still
/// showing a raw decimal ("0.12 h"), which doesn't match Odoo's own
/// HH:MM-style duration display and read as a mismatch between the app
/// and Odoo even though the underlying value was the same.
String _fmtHours(double hours) {
  final totalMinutes = (hours * 60).round();
  final h = totalMinutes ~/ 60;
  final m = totalMinutes % 60;
  if (h == 0) return '${m}m';
  if (m == 0) return '${h}h';
  return '${h}h ${m}m';
}

/// Formats an Odoo date string (`YYYY-MM-DD...`) as `Mon D, YYYY`.
/// Returns an empty string for empty input and [raw] unchanged when it is not a dated string.
String _fmtDate(String raw) {
  if (raw.isEmpty) return '';
  final parts = raw.split('-');
  if (parts.length < 3) return raw;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final m = int.tryParse(parts[1]) ?? 0;
  final d = int.tryParse(parts[2]) ?? 0;
  return '${months[(m - 1).clamp(0, 11)]} $d, ${parts[0]}';
}

/// Thin divider placed between rows of the info list.
Widget _sectionDivider(bool isDark) => Divider(
  height: 1,
  thickness: 1,
  color: isDark ? AppColors.elevatedDark : AppColors.inputFillLight,
);

/// Body of the task detail "Info" tab.
/// Lists the task's key facts (project, deadline, dates, tags, ...) as label/value
/// rows, followed by a "More details" group of less common fields.
class InfoContent extends StatelessWidget {
  /// Task whose information is displayed.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Whether to show the "Under Warranty" row (only for tasks of warranty-enabled projects).
  final bool showWarrantySection;
  /// Whether to show the worksheet template row.
  final bool showWorksheetSection;
  const InfoContent({
    super.key,
    required this.task,
    required this.isDark,
    this.showWarrantySection = false,
    this.showWorksheetSection = false,
  });

  @override
  /// Builds the primary rows and the "More details" rows, skipping any whose value
  /// is empty, or an empty state when there is nothing to show.
  Widget build(BuildContext context) {
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: isDark ? Colors.white38 : Colors.black38,
    );
    final valueStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: isDark ? Colors.white : Colors.black87,
    );

    final allocFmt = task.allocatedHours > 0
        ? _fmtHours(task.allocatedHours)
        : '';
    final deadlineFmt = task.deadline.isNotEmpty
        ? _fmtDate(task.deadline)
        : 'No deadline';
    final createdFmt = _fmtDate(task.createDate);

    final rows = <_InfoRow>[
      if (task.projectName.isNotEmpty) _InfoRow('Project', task.projectName),
      _InfoRow('Deadline', deadlineFmt),
      if (createdFmt.isNotEmpty) _InfoRow('Created', createdFmt),
      if (allocFmt.isNotEmpty) _InfoRow('Allocated', allocFmt),
      if (showWorksheetSection && task.worksheetTemplateName.isNotEmpty)
        _InfoRow('Worksheet', task.worksheetTemplateName),
      if (showWarrantySection)
        _InfoRow('Under Warranty', task.underWarranty ? 'Yes' : 'No'),
      if (task.tagNames.isNotEmpty) _InfoRow('Tags', task.tagNames),
    ];

    // description lives in its own tab — not shown here
    final extraRows = <_InfoRow>[
      if (task.parentTaskName.isNotEmpty)
        _InfoRow('Parent Task', task.parentTaskName),
      if (task.companyName.isNotEmpty) _InfoRow('Company', task.companyName),
      if (task.sequence > 0) _InfoRow('Sequence', task.sequence.toString()),
      if (task.emailCc.isNotEmpty) _InfoRow('Email CC', task.emailCc),
      if (task.dateAssign.isNotEmpty)
        _InfoRow('Assigning Date', task.dateAssign),
      if (task.dateLastStageUpdate.isNotEmpty)
        _InfoRow('Last Stage Update', task.dateLastStageUpdate),
      // Odoo 20 Planning only — travel time/distance either side of the
      // visit, shown read-only (the same way Odoo's own slot form does).
      if ((task.travelTimeIn ?? 0) > 0)
        _InfoRow('Travel In', _fmtHours(task.travelTimeIn!)),
      if ((task.travelTimeOut ?? 0) > 0)
        _InfoRow('Travel Out', _fmtHours(task.travelTimeOut!)),
      if ((task.travelDistanceIn ?? 0) > 0)
        _InfoRow(
          'Distance In',
          '${task.travelDistanceIn!.toStringAsFixed(1)} km',
        ),
      if ((task.travelDistanceOut ?? 0) > 0)
        _InfoRow(
          'Distance Out',
          '${task.travelDistanceOut!.toStringAsFixed(1)} km',
        ),
    ];

    if (rows.isEmpty && extraRows.isEmpty) {
      return SizedBox(
        height: 280,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Lottie.asset(
                'assets/lotties/empty ghost.json',
                width: 130,
                height: 130,
                fit: BoxFit.contain,
              ),
              Text(
                'No info available',
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Primary rows ────────────────────────────────────────
          for (int i = 0; i < rows.length; i++) ...[
            _buildRow(rows[i], labelStyle, valueStyle, isDark),
            if (i < rows.length - 1) _sectionDivider(isDark),
          ],

          // ── Extra detail rows (parent, company, sequence, etc.) ─
          if (extraRows.isNotEmpty) ...[
            if (rows.isNotEmpty) _sectionDivider(isDark),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Text(
                'MORE DETAILS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white38 : Colors.black38,
                  letterSpacing: 0.8,
                ),
              ),
            ),
            for (int i = 0; i < extraRows.length; i++) ...[
              _buildRow(extraRows[i], labelStyle, valueStyle, isDark),
              if (i < extraRows.length - 1) _sectionDivider(isDark),
            ],
          ],
        ],
      ),
    );
  }

  /// Builds one label/value row; the `Tags` row renders its comma-separated value as chips.
  Widget _buildRow(
    _InfoRow row,
    TextStyle labelStyle,
    TextStyle valueStyle,
    bool isDark,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 110, child: Text(row.label, style: labelStyle)),
          const SizedBox(width: 16),
          Expanded(
            child: row.label == 'Tags'
                ? Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: row.value
                        .split(', ')
                        .map(
                          (tag) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.elevatedDark
                                  : AppColors.inputFillLight,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              tag,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  )
                : Text(row.value, style: valueStyle),
          ),
        ],
      ),
    );
  }
}

/// A single label/value pair displayed by [InfoContent].
class _InfoRow {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);
}
