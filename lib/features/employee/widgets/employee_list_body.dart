import 'package:flutter/material.dart';
import '../../../shared/widgets/animations/animations.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../../shared/widgets/group_by/app_group_expansion_tile.dart';
import '../../../shared/widgets/group_by/group_expansion_header.dart';
import '../model/employee_filter.dart';
import '../model/employee_model.dart';
import '../pages/employee_detail_screen.dart';
import '../provider/employee_provider.dart';
import 'employee_card.dart';
import '../../../core/services/odoo_session_manager.dart';
import 'employee_shimmer.dart';

/// Body of the employee list screen, driven by [AssigneeProvider].
///
/// Shows a shimmer while loading, an error widget with retry, an empty state
/// (with a "clear filters" action when filtered), or the plain / grouped list
/// with pull-to-refresh. Tapping a card opens the employee detail screen.
class AssigneeListBody extends StatelessWidget {
  const AssigneeListBody({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<AssigneeProvider>();

    if (p.isLoading) return EmployeeShimmerList(isDark: isDark);

    if (p.error != null) {
      return CommonErrorWidget.forError(
        title: 'Failed to Load Employees',
        error: p.error!,
        onRetry: () {
            OdooSessionManager.recheckServer();
            context.read<AssigneeProvider>().fetchAssignees();
          },
      );
    }

    if (p.assignees.isEmpty) {
      final hasFilter = p.hasActiveFilter || p.search.isNotEmpty;
      return EmptyState(
        lottieAsset: 'assets/lotties/empty ghost.json',
        title: 'No Employees Found',
        subtitle: hasFilter
            ? 'No employees match your current filter'
            : 'No employees available',
        isFiltered: hasFilter,
        actionLabel: 'Retry',
        onAction: hasFilter
            ? () => context.read<AssigneeProvider>().clearFilters()
            : () => context.read<AssigneeProvider>().fetchAssignees(),
      );
    }

    final grouped = p.grouped;
    final isGrouped = p.groupBy != AssigneeGroupBy.none;

    return RefreshIndicator(
      color: primaryColor,
      onRefresh: () => context.read<AssigneeProvider>().refresh(),
      child: isGrouped
          ? _GroupedAssigneeList(grouped: grouped, isDark: isDark)
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              itemCount: grouped['']?.length ?? 0,
              itemBuilder: (_, i) {
                final a = grouped['']![i];
                return FadeSlideIn(
                  index: i,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => EmployeeDetailScreen(assignee: a),
                        ),
                      ),
                      child: PressableScale(
                        child: AssigneeCard(assignee: a, isDark: isDark),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Collapsible grouped list of assignees, one expansion tile per group key.
///
/// Provides expand-all / collapse-all controls; groups start expanded.
class _GroupedAssigneeList extends StatefulWidget {
  final Map<String, List<AssigneeModel>> grouped;
  final bool isDark;

  const _GroupedAssigneeList({
    required this.grouped,
    required this.isDark,
  });

  @override
  State<_GroupedAssigneeList> createState() => _GroupedAssigneeListState();
}

/// State for [_GroupedAssigneeList]; remembers which groups are expanded.
class _GroupedAssigneeListState extends State<_GroupedAssigneeList> {
  /// Expanded flag per group key; a missing key means expanded.
  final Map<String, bool> _expandedGroups = {};

  /// Whether every group is currently expanded.
  bool get _allExpanded =>
      widget.grouped.keys.every((key) => _expandedGroups[key] ?? true);

  /// Whether at least one group is currently expanded.
  bool get _anyExpanded =>
      widget.grouped.keys.any((key) => _expandedGroups[key] ?? true);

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
          final assignees = widget.grouped[key]!;
          final isExpanded = _expandedGroups[key] ?? true;

          return AppGroupExpansionTile(
            label: key,
            count: assignees.length,
            itemLabel: 'member',
            isDark: widget.isDark,
            isExpanded: isExpanded,
            icon: HugeIcons.strokeRoundedUser02,
            onToggle: () {
              setState(() {
                _expandedGroups[key] = !isExpanded;
              });
            },
            children: assignees.map((a) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EmployeeDetailScreen(assignee: a),
                    ),
                  ),
                  child: AssigneeCard(assignee: a, isDark: widget.isDark),
                ),
              );
            }).toList(),
          );
        }),
      ],
    );
  }
}
