import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/sheets/filter_bottom_sheet.dart';
import '../model/shift_model.dart';
import '../provider/shift_list_provider.dart';

/// Filter & Group By for the Shifts list, on the app's shared sheet.
class ShiftFilterSheet {
  /// Private constructor; this class only exposes static members.
  ShiftFilterSheet._();

  /// Group By choices offered in the sheet, with their helper captions.
  static const _groupByOptions = <GroupByOption<ShiftGroupBy>>[
    GroupByOption(ShiftGroupBy.none, 'None', 'Display as a simple list'),
    GroupByOption(ShiftGroupBy.day, 'Day', 'Group shifts by their start day'),
    GroupByOption(ShiftGroupBy.status, 'Status', 'Group shifts by status'),
    GroupByOption(ShiftGroupBy.project, 'Project', 'Group shifts by project'),
  ];

  /// Values are a [ShiftFilter] or a [ShiftState].
  static Future<void> show(BuildContext context) {
    final p = context.read<ShiftListProvider>();
    return FilterBottomSheet.show<Object, ShiftGroupBy>(
      context,
      filterSections: [
        const FilterSection<Object>(title: 'Show', [
          (ShiftFilter.mine, 'My Shifts'),
        ]),
        FilterSection<Object>(title: 'Status', [
          for (final s in ShiftState.values) (s, s.label),
        ]),
      ],
      initialSelected: <Object>{if (p.mine) ShiftFilter.mine, ...p.states},
      groupByOptions: _groupByOptions,
      initialGroupBy: p.groupBy,
      onApply: (selected, groupBy) => p.applyFilters(
        mine: selected.contains(ShiftFilter.mine),
        states: selected.whereType<ShiftState>().toSet(),
        groupBy: groupBy,
      ),
      onClearAll: p.clearFilters,
    );
  }
}
