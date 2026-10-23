import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/filters/filter_status_row.dart';
import '../model/task_filter.dart';
import '../provider/task_provider.dart';
import '../widgets/task_list_body.dart';
import '../widgets/task_search_bar.dart';

class TaskListScreen extends StatelessWidget {
  const TaskListScreen({super.key});

  static Route<void> route() =>
      MaterialPageRoute(builder: (_) => const _TaskListScreenWrapper());

  @override
  Widget build(BuildContext context) => const _TaskListScreenWrapper();
}

class _TaskListScreenWrapper extends StatelessWidget {
  const _TaskListScreenWrapper();

  @override
  Widget build(BuildContext context) {
    return const _TaskListView();
  }
}

class _TaskListView extends StatefulWidget {
  const _TaskListView();

  @override
  State<_TaskListView> createState() => _TaskListViewState();
}

class _TaskListViewState extends State<_TaskListView> {
  final _searchCtrl = TextEditingController();
  late final TaskProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = context.read<TaskProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_provider.tasks.isEmpty && !_provider.isLoading) {
        _provider.init();
      }
    });
  }

  void _onProviderChanged() {
    /// When reset() clears tasks and loading stops, re-fetch from Odoo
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
          canPrev:        p.canGoPrev,
          canNext:        p.canGoNext,
          onPrev:         () => context.read<TaskProvider>().prevPage(),
          onNext:         () => context.read<TaskProvider>().nextPage(),
          hasMultiplePages: p.totalPages > 1,
          hasRecords:     p.totalCount > 0,
        ),
        const Expanded(child: TaskListBody()),
      ],
    );
  }
}
