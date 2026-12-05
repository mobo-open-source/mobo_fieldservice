import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/filters/filter_status_row.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../model/timesheet_entry_model.dart';
import '../provider/timesheet_list_provider.dart';
import '../widgets/timesheet_filter_sheet.dart';
import '../widgets/timesheet_list_body.dart';

/// The Timesheet tab: search bar, filter / pagination status row and the list.
///
/// Loads data from [TimesheetListProvider] the first time it is shown and
/// refreshes it on later visits.
class TimesheetListScreen extends StatefulWidget {
  const TimesheetListScreen({super.key});

  @override
  State<TimesheetListScreen> createState() => _TimesheetListScreenState();
}

/// State for [TimesheetListScreen]; owns the search controller and listens to
/// the provider so a reset triggers a reload.
class _TimesheetListScreenState extends State<TimesheetListScreen> {
  /// Controller for the search field; cleared from the empty state.
  final _searchCtrl = TextEditingController();
  /// The shared provider, kept so its listener can be removed in [dispose].
  late final TimesheetListProvider _provider;

  /// Subscribes to the provider and, after the first frame, either runs the initial
  /// load or refreshes data that was already fetched.
  @override
  void initState() {
    super.initState();
    _provider = context.read<TimesheetListProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_provider.hasFetched) {
        _provider.init();
      } else {
        _provider.refresh();
      }
    });
  }

  /// Reloads when the provider was reset (e.g. on account switch) and has nothing
  /// fetched, is idle and has no error.
  void _onProviderChanged() {
    if (!_provider.hasFetched && !_provider.isLoading && _provider.error == null) {
      _provider.init();
    }
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Builds the search bar, the filter / pagination row and the list body.
  ///
  /// Pagination controls are only enabled when the list is not grouped, since a
  /// grouped load fetches every record at once.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<TimesheetListProvider>();

    return Column(
      children: [
        _SearchBar(ctrl: _searchCtrl, isDark: isDark),
        FilterStatusRow(
          filterCount:    p.hasActiveFilter ? 1 : 0,
          groupByLabel:   p.groupBy != TimesheetGroupBy.none ? p.groupBy.label : null,
          isDark:         isDark,
          paginationText: p.paginationText,
          canPrev:        p.groupBy == TimesheetGroupBy.none && p.canGoPrev,
          canNext:        p.groupBy == TimesheetGroupBy.none && p.canGoNext,
          onPrev:         () => context.read<TimesheetListProvider>().prevPage(),
          onNext:         () => context.read<TimesheetListProvider>().nextPage(),
          hasMultiplePages: p.groupBy == TimesheetGroupBy.none && p.totalPages > 1,
          hasRecords:     p.totalCount > 0,
        ),
        Expanded(
          child: TimesheetListBody(
            clearSearch: () => _searchCtrl.clear(),
          ),
        ),
      ],
    );
  }
}



/// Search field and filter button for the timesheet list.
///
/// The filter button shows as active when a date filter or group-by is set.
class _SearchBar extends StatelessWidget {
  final TextEditingController ctrl;
  final bool isDark;

  const _SearchBar({required this.ctrl, required this.isDark});

  /// Builds the search bar wired to [TimesheetListProvider.setSearch].
  @override
  Widget build(BuildContext context) {
    final p = context.watch<TimesheetListProvider>();
    final hasFilter =
        p.hasActiveFilter || p.groupBy != TimesheetGroupBy.none;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: MoboSearchBar(
        controller: ctrl,
        hintText: 'Search task or description…',
        hasActiveFilter: hasFilter,
        onFilterTap: () => TimesheetFilterSheet.show(context),
        onChanged: (v) => context.read<TimesheetListProvider>().setSearch(v),
      ),
    );
  }
}

