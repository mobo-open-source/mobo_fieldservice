import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../provider/task_provider.dart';
import 'task_filter_sheet.dart';

class TaskSearchBar extends StatelessWidget {
  final TextEditingController ctrl;
  final bool isDark;

  const TaskSearchBar({super.key, required this.ctrl, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final hasFilter = context.watch<TaskProvider>().hasActiveFilter;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: MoboSearchBar(
        controller: ctrl,
        hintText: 'Search by task name',
        hasActiveFilter: hasFilter,
        onFilterTap: () => TaskFilterSheet.show(context),
        onChanged: (v) => context.read<TaskProvider>().setSearch(v),
      ),
    );
  }
}
