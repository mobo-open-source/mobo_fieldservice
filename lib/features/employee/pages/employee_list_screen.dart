import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../../shared/widgets/filters/filter_status_row.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../model/employee_filter.dart';
import '../provider/employee_provider.dart';
import '../widgets/employee_filter_sheet.dart';
import '../widgets/employee_list_body.dart';

/// Assignee list tab: search bar, filter status row and the paged list.
///
/// State lives in [AssigneeProvider]; the first fetch happens after the first
/// frame, and later visits refresh the list.
class AssigneeListScreen extends StatefulWidget {
  const AssigneeListScreen({super.key});

  @override
  State<AssigneeListScreen> createState() => _AssigneeListScreenState();
}

/// State for [AssigneeListScreen]; owns the search controller and triggers loading.
class _AssigneeListScreenState extends State<AssigneeListScreen> {
  /// Controller of the search box.
  final _searchCtrl = TextEditingController();
  /// The shared assignee provider, captured once in [initState].
  late final AssigneeProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = context.read<AssigneeProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_provider.hasFetched) {
        _provider.fetchAssignees();
      } else {
        _provider.refresh();
      }
    });
  }

  /// Fetches the assignees if the provider was reset (for example on a company switch) and nothing is loading.
  void _onProviderChanged() {
    if (!_provider.hasFetched && !_provider.isLoading && _provider.error == null) {
      _provider.fetchAssignees();
    }
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<AssigneeProvider>();

    return Column(
      children: [
        _SearchBar(ctrl: _searchCtrl, isDark: isDark),

        FilterStatusRow(
          filterCount:    p.filters.length,
          groupByLabel:   p.groupBy != AssigneeGroupBy.none ? p.groupBy.label : null,
          isDark:         isDark,
          paginationText: p.paginationText,
          canPrev: p.canGoPrev,
          canNext: p.canGoNext,
          onPrev: () => context.read<AssigneeProvider>().prevPage(),
          onNext: () => context.read<AssigneeProvider>().nextPage(),
          hasMultiplePages: p.totalPages > 1,
          hasRecords: p.totalCount > 0,
        ),

        const Expanded(child: AssigneeListBody()),
      ],
    );
  }
}

/// Search box with a filter button that opens the assignee filter sheet.
class _SearchBar extends StatelessWidget {
  final TextEditingController ctrl;
  final bool isDark;

  const _SearchBar({required this.ctrl, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final hasFilter = context.watch<AssigneeProvider>().hasActiveFilter;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: MoboSearchBar(
        controller: ctrl,
        hintText: 'Search assignees',
        hasActiveFilter: hasFilter,
        onFilterTap: () => AssigneeFilterSheet.show(context),
        onChanged: (v) => context.read<AssigneeProvider>().setSearch(v),
      ),
    );
  }
}
