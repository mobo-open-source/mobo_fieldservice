import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../model/employee_filter.dart';
import '../provider/employee_provider.dart';
import '../../../shared/widgets/sheets/filter_bottom_sheet.dart';

class AssigneeFilterSheet {
  AssigneeFilterSheet._();

  static const _sections = <FilterSection<AssigneeFilterBy>>[
    FilterSection([
      (AssigneeFilterBy.myDepartment, 'My Department'),
      (AssigneeFilterBy.myTeam, 'My Team'),
      (AssigneeFilterBy.archived, 'Archived'),
    ]),
  ];

  static const _groupByOptions = <GroupByOption<AssigneeGroupBy>>[
    GroupByOption(AssigneeGroupBy.none, 'None', 'Display as a simple list'),
    GroupByOption(AssigneeGroupBy.department, 'Department', 'Group employees by department'),
    GroupByOption(AssigneeGroupBy.jobTitle, 'Job Title', 'Group employees by job title'),
    GroupByOption(AssigneeGroupBy.manager, 'Manager', 'Group employees by their manager'),
  ];

  static Future<void> show(BuildContext context) {
    final p = context.read<AssigneeProvider>();
    return FilterBottomSheet.show<AssigneeFilterBy, AssigneeGroupBy>(
      context,
      filterSections: _sections,
      initialSelected: p.filters,
      groupByOptions: _groupByOptions,
      initialGroupBy: p.groupBy,
      onApply: (selected, groupBy) async {
        p.setGroupBy(groupBy);
        await p.setFilters(selected);
      },
      onClearAll: () => p.clearFilters(),
    );
  }
}
