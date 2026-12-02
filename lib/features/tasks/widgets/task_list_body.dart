import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../../../shared/widgets/animations/animations.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../model/task_filter.dart';
import '../model/task_model.dart';
import '../provider/task_provider.dart';
import 'kanban/task_kanban_board.dart';
import 'kanban/task_kanban_shimmer.dart';
import 'task_card.dart';

import '../../../shared/widgets/group_by/app_group_expansion_tile.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../shared/widgets/group_by/group_expansion_header.dart';

/// The Task tab's body: loading / error / empty states shared by both views,
/// then either the Kanban board or the list, per [TaskProvider.viewMode].
class TaskListBody extends StatelessWidget {
  const TaskListBody({super.key});

  /// Cross-fades between the loading, error, empty and content states.
  @override
  Widget build(BuildContext context) {
    final p = context.watch<TaskProvider>();
    // Cross-fade between loading / error / empty / list instead of popping.
    // The view is part of the key so a Kanban <-> List switch cross-fades too.
    final state = p.isLoading
        ? 'loading'
        : p.error != null
            ? 'error'
            : p.tasks.isEmpty
                ? 'empty'
                : 'content';
    return SmoothSwitcher(
      stateKey: '${p.viewMode.name}-$state',
      child: _content(context, p),
    );
  }

  /// Builds the widget for the current [TaskProvider] state: shimmer while loading,
  /// an error with retry, an empty state (with a clear-filters action when
  /// filtered), the Kanban board, or the flat / grouped pull-to-refresh list.
  Widget _content(BuildContext context, TaskProvider p) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (p.isLoading) {
      return p.isKanban
          ? TaskKanbanShimmer(isDark: isDark)
          : _TaskShimmerList(isDark: isDark);
    }

    if (p.error != null) {
      return CommonErrorWidget(
        title: 'Failed to Load Tasks',
        message: p.error.toString(),
        onRetry: () {
            // Ask the server what it has again (a module may have been
            // installed meanwhile), then reload with the same search.
            OdooSessionManager.recheckServer();
            context.read<TaskProvider>().fetchTasks();
          },
      );
    }

    if (p.tasks.isEmpty) {
      final hasFilter = p.hasActiveFilter || p.search.isNotEmpty;
      return EmptyState(
        lottieAsset: 'assets/lotties/empty ghost.json',
        title: 'No Tasks Found',
        subtitle: hasFilter
            ? 'No tasks match your current filter'
            : 'You have no tasks assigned yet',
        isFiltered: hasFilter,
        actionLabel: 'Retry',
        onAction: hasFilter
            ? () => context.read<TaskProvider>().clearFilters()
            : () => context.read<TaskProvider>().fetchTasks(),
      );
    }

    if (p.isKanban) return TaskKanbanBoard(isDark: isDark);

    final grouped = p.grouped;
    final isGrouped = p.groupBy != TaskGroupBy.none;

    return RefreshIndicator(
      color: primaryColor,
      onRefresh: () => context.read<TaskProvider>().refresh(),
      child: isGrouped
          ? _GroupedTaskList(grouped: grouped, isDark: isDark)
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              itemCount: grouped['']?.length ?? 0,
              itemBuilder: (_, i) {
                final task = grouped['']![i];
                return FadeSlideIn(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: PressableScale(
                      child: TaskCard(task: task, isDark: isDark),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Task list split into collapsible groups (stage, project, priority or
/// deadline), with expand-all / collapse-all controls.
///
/// [grouped] maps a group label to its tasks.
class _GroupedTaskList extends StatefulWidget {
  final Map<String, List<TaskModel>> grouped;
  final bool isDark;

  const _GroupedTaskList({
    required this.grouped,
    required this.isDark,
  });

  @override
  State<_GroupedTaskList> createState() => _GroupedTaskListState();
}

/// State for [_GroupedTaskList]; remembers which groups are expanded.
class _GroupedTaskListState extends State<_GroupedTaskList> {
  /// Expanded flag per group label; a group missing from the map counts as expanded.
  final Map<String, bool> _expandedGroups = {};

  /// Whether every group is currently expanded.
  bool get _allExpanded =>
      widget.grouped.keys.every((key) => _expandedGroups[key] ?? true);

  /// Whether at least one group is currently expanded.
  bool get _anyExpanded =>
      widget.grouped.keys.any((key) => _expandedGroups[key] ?? true);

  /// Builds the expand/collapse header followed by one expansion tile per group.
  @override
  Widget build(BuildContext context) {
    final sortedKeys = widget.grouped.keys.toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
      children: [
        GroupExpansionHeader(
          groupCount: sortedKeys.length,
          allExpanded: _allExpanded,
          anyExpanded: _anyExpanded,
          isDark: widget.isDark,
          onExpandAll: () {
            setState(() {
              for (final key in sortedKeys) {
                _expandedGroups[key] = true;
              }
            });
          },
          onCollapseAll: () {
            setState(() {
              for (final key in sortedKeys) {
                _expandedGroups[key] = false;
              }
            });
          },
        ),
        ...sortedKeys.map((key) {
          final tasks = widget.grouped[key]!;
          final isExpanded = _expandedGroups[key] ?? true;

          return AppGroupExpansionTile(
            label: key,
            count: tasks.length,
            itemLabel: 'task',
            isDark: widget.isDark,
            isExpanded: isExpanded,
            icon: HugeIcons.strokeRoundedTask01,
            onToggle: () {
              setState(() {
                _expandedGroups[key] = !isExpanded;
              });
            },
            children: tasks.map((task) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: PressableScale(
                  child: TaskCard(task: task, isDark: widget.isDark),
                ),
              );
            }).toList(),
          );
        }),
      ],
    );
  }
}

/// ── Shimmer loading list ──────────────────────────────────────────────────────

/// Loading skeleton for the flat task list: eight placeholder cards.
class _TaskShimmerList extends StatelessWidget {
  final bool isDark;
  const _TaskShimmerList({required this.isDark});

  /// Builds the shimmering placeholder list.
  @override
  Widget build(BuildContext context) {
    final base      = isDark ? AppColors.elevatedDark : AppColors.dividerLight;
    final highlight = isDark ? AppColors.shimmerHighDark : const Color(0xFFF5F5F5);

    return Shimmer.fromColors(
      baseColor:      base,
      highlightColor: highlight,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        itemCount: 8,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 64,
                      height: 22,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  height: 11,
                  width: 140,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 11,
                  width: 200,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


