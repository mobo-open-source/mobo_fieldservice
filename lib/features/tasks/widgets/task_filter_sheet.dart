import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../model/task_filter.dart';
import '../provider/task_provider.dart';
import '../../../shared/widgets/sheets/filter_bottom_sheet.dart';

/// Opens the task filter / group-by bottom sheet and applies the result to
/// [TaskProvider].
class TaskFilterSheet {
  TaskFilterSheet._();

  /// Static filter sections (Status, Priority, Time); the Stage section is built
  /// at runtime from the server stages and inserted after Status.
  static const _sections = <FilterSection<Object>>[
    FilterSection(title: 'Status', [
      (TaskFilterBy.openTasks, 'Open Tasks'),
      (TaskFilterBy.closedTasks, 'Closed Tasks'),
      (TaskFilterBy.myTasks, 'My Tasks'),
      (TaskFilterBy.unassigned, 'Unassigned'),
      (TaskFilterBy.archived, 'Archived'),
    ]),
    FilterSection(title: 'Priority', [
      (TaskFilterBy.priorityHigh, 'High'),
      (TaskFilterBy.priorityMedium, 'Medium'),
      (TaskFilterBy.priorityNormal, 'Normal'),
    ]),
    FilterSection(title: 'Time', [
      (TaskFilterBy.withDeadline, 'Has Deadline'),
      (TaskFilterBy.overdue, 'Overdue'),
      (TaskFilterBy.dueToday, 'Due Today'),
      (TaskFilterBy.dueThisWeek, 'Due This Week'),
    ]),
  ];

  /// Group-by choices offered in the sheet.
  static const _groupByOptions = <GroupByOption<TaskGroupBy>>[
    GroupByOption(TaskGroupBy.none, 'None', 'Display as a simple list'),
    GroupByOption(TaskGroupBy.stage, 'Stage', 'Group tasks by their current stage'),
    GroupByOption(TaskGroupBy.project, 'Project', 'Group tasks by project'),
    GroupByOption(TaskGroupBy.priority, 'Priority', 'Group tasks by priority level'),
    GroupByOption(TaskGroupBy.deadline, 'Deadline', 'Group tasks by deadline date'),
  ];

  /// Filter values are either a [TaskFilterBy] or a stage name ([String]),
  /// so the Stage section can be built from the server's real stages.
  static Future<void> show(BuildContext context) async {
    final p = context.read<TaskProvider>();
    if (p.stageOptions.isEmpty) await p.fetchStageOptions();
    if (!context.mounted) return;

    final sections = <FilterSection<Object>>[
      _sections.first,
      if (p.stageOptions.isNotEmpty)
        FilterSection<Object>(title: 'Stage', [
          for (final o in p.stageOptions) (o.name, o.name),
        ]),
      ..._sections.skip(1),
    ];

    return FilterBottomSheet.show<Object, TaskGroupBy>(
      context,
      filterSections: sections,
      initialSelected: <Object>{
        ...p.selectedFilters,
        ...p.selectedStageNames,
      },
      groupByOptions: _groupByOptions,
      initialGroupBy: p.groupBy,
      onApply: (selected, groupBy) async {
        await p.setGroupBy(groupBy);
        await p.setFilters(
          selected.whereType<TaskFilterBy>().toSet(),
          stageNames: selected.whereType<String>().toSet(),
        );
      },
      onClearAll: () => p.clearFilters(),
    );
  }
}
