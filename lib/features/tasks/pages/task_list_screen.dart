import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/services/fsm_gateway.dart';
import '../../../shared/widgets/filters/filter_status_row.dart';
import '../../shifts/pages/shift_list_screen.dart';
import '../model/task_filter.dart';
import '../provider/task_provider.dart';
import '../widgets/task_list_body.dart';
import '../widgets/task_search_bar.dart';
import '../widgets/task_view_selector.dart';

/// Root screen of the Tasks tab.
///
/// Shows the task list/kanban (Odoo 17-19) or the shift list (Odoo 20, Planning),
/// depending on what [FsmGateway] reports for the connected server.
class TaskListScreen extends StatefulWidget {
  const TaskListScreen({super.key});

  /// Returns a route that opens this screen.
  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const TaskListScreen());

  @override
  State<TaskListScreen> createState() => _TaskListScreenState();
}

/// Odoo 20 (Planning-based Field Service): the tab lists shifts, on their
/// own pages. Odoo 17-19 keep this task list exactly as before -- it is
/// also what shows while the server check is still running. Follows
/// [FsmGateway.planningNotifier], like the tab's "Shift" label, so the two
/// always agree.
class _TaskListScreenState extends State<TaskListScreen> {
  /// Starts the server-version check; the answer arrives through
  /// [FsmGateway.planningNotifier].
  @override
  void initState() {
    super.initState();
    // Its answer arrives through FsmGateway.planningNotifier.
    unawaited(FsmGateway.isPlanning());
  }

  /// Switches between the shift list and the task list as the planning flag changes.
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: FsmGateway.planningNotifier,
    builder: (context, planning, _) => planning
        ? const ShiftListScreen()
        : const _TaskListScreenWrapper(),
  );
}

/// Thin wrapper that hosts the task list view (Odoo 17-19 and while the server check runs).
class _TaskListScreenWrapper extends StatelessWidget {
  const _TaskListScreenWrapper();

  @override
  Widget build(BuildContext context) {
    return const _TaskListView();
  }
}

/// Task list screen body: search bar, filter/pagination row and the list or kanban.
class _TaskListView extends StatefulWidget {
  const _TaskListView();

  @override
  State<_TaskListView> createState() => _TaskListViewState();
}

/// State for [_TaskListView]; loads tasks through the shared [TaskProvider].
class _TaskListViewState extends State<_TaskListView> {
  final _searchCtrl = TextEditingController();
  late final TaskProvider _provider;

  /// Subscribes to the provider and, after the first frame, fetches the first page or
  /// refreshes data that was already loaded.
  @override
  void initState() {
    super.initState();
    _provider = context.read<TaskProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_provider.hasFetched) {
        _provider.init();
      } else {
        _provider.refresh();
      }
    });
  }

  /// Re-fetches tasks when the provider was reset (data cleared, nothing loading, no error).
  void _onProviderChanged() {
    // When reset() clears tasks and loading stops, re-fetch from Odoo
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

  /// Builds the search bar, the filter status row (counts, group-by, pagination, view
  /// selector) and the task list body.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p      = context.watch<TaskProvider>();

    return Column(
      children: [
        TaskSearchBar(ctrl: _searchCtrl, isDark: isDark),
        FilterStatusRow(
          filterCount:    p.selectedFilters.length + p.selectedStageNames.length,
          groupByLabel:   p.groupBy == TaskGroupBy.none ? null : p.groupBy.label,
          isDark:         isDark,
          paginationText: p.paginationText,
          canPrev:        p.groupBy == TaskGroupBy.none && p.canGoPrev,
          canNext:        p.groupBy == TaskGroupBy.none && p.canGoNext,
          onPrev:         () => context.read<TaskProvider>().prevPage(),
          onNext:         () => context.read<TaskProvider>().nextPage(),
          hasMultiplePages: p.groupBy == TaskGroupBy.none && p.totalPages > 1,
          hasRecords:     p.totalCount > 0,
          // Kanban is Odoo's default Field Service view; the list is the
          // other option. (The board is one "page", so p.totalPages is 1 and
          // the arrows stay hidden there; the count pill still shows.)
          viewSelector: TaskViewSelector(
            mode:      p.viewMode,
            isDark:    isDark,
            onChanged: (m) => context.read<TaskProvider>().setViewMode(m),
          ),
        ),
        const Expanded(child: TaskListBody()),
      ],
    );
  }
}
