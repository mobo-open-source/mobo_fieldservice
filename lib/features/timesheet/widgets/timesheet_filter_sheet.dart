import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../model/timesheet_entry_model.dart';
import '../provider/timesheet_list_provider.dart';
import '../../../shared/widgets/sheets/filter_bottom_sheet.dart';

class TimesheetFilterSheet {
  TimesheetFilterSheet._();

  static const _sections = <FilterSection<TimesheetDateFilter>>[
    FilterSection(title: 'Date', [
      (TimesheetDateFilter.all, 'All'),
      (TimesheetDateFilter.today, 'Today'),
      (TimesheetDateFilter.yesterday, 'Yesterday'),
      (TimesheetDateFilter.thisWeek, 'This Week'),
      (TimesheetDateFilter.thisMonth, 'This Month'),
    ]),
  ];

  static const _groupByOptions = <GroupByOption<TimesheetGroupBy>>[
    GroupByOption(TimesheetGroupBy.none, 'None', 'Display as a simple list'),
    GroupByOption(TimesheetGroupBy.task, 'Task', 'Group entries by task'),
    GroupByOption(TimesheetGroupBy.day, 'Day', 'Group entries by day'),
    GroupByOption(TimesheetGroupBy.week, 'Week', 'Group entries by week'),
    GroupByOption(TimesheetGroupBy.month, 'Month', 'Group entries by month'),
    GroupByOption(TimesheetGroupBy.quarter, 'Quarter', 'Group entries by quarter'),
    GroupByOption(TimesheetGroupBy.year, 'Year', 'Group entries by year'),
  ];

  static Future<void> show(BuildContext context) {
    final p = context.read<TimesheetListProvider>();
    return FilterBottomSheet.show<TimesheetDateFilter, TimesheetGroupBy>(
      context,
      filterSections: _sections,
      initialSelected: {p.dateFilter},
      allowMultipleFilters: false,
      groupByOptions: _groupByOptions,
      initialGroupBy: p.groupBy,
      onApply: (selected, groupBy) async {
        p.setGroupBy(groupBy);
        await p.setDateFilter(
          selected.isEmpty ? TimesheetDateFilter.all : selected.first,
        );
      },
      onClearAll: () => p.clearFilters(),
    );
  }
}
