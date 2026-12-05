import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../model/employee_filter.dart';
import '../provider/employee_provider.dart';
import '../../../shared/widgets/sheets/filter_bottom_sheet.dart';

/// Opens the filter / group-by bottom sheet for the employee list.
///
/// Static-only helper wired to [AssigneeProvider].
class AssigneeFilterSheet {
  /// Private constructor; this class only exposes static members.
  AssigneeFilterSheet._();

  /// Filter checkbox sections offered by the sheet (department, team, archived).
  static const _sections = <FilterSection<AssigneeFilterBy>>[
    FilterSection([
      (AssigneeFilterBy.myDepartment, 'My Department'),
      (AssigneeFilterBy.myTeam, 'My Team'),
      (AssigneeFilterBy.archived, 'Archived'),
    ]),
  ];

  /// Group-by choices offered by the sheet.
  static const _groupByOptions = <GroupByOption<AssigneeGroupBy>>[
    GroupByOption(AssigneeGroupBy.none, 'None', 'Display as a simple list'),
    GroupByOption(AssigneeGroupBy.department, 'Department', 'Group employees by department'),
    GroupByOption(AssigneeGroupBy.jobTitle, 'Job Title', 'Group employees by job title'),
    GroupByOption(AssigneeGroupBy.manager, 'Manager', 'Group employees by their manager'),
  ];

  /// Shows the sheet seeded with the provider's current filters and grouping.
  ///
  /// Applying updates the grouping and filters on [AssigneeProvider]; clearing all
  /// resets the filters. Completes when the sheet is dismissed.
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
