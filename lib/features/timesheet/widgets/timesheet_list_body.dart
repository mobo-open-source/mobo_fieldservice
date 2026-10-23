import 'package:flutter/material.dart';
import '../../../shared/widgets/animations/animations.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:provider/provider.dart';

import '../../../core/services/timesheet_availability_service.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../../shared/widgets/group_by/app_group_expansion_tile.dart';
import '../../../shared/widgets/group_by/group_expansion_header.dart';
import '../model/timesheet_entry_model.dart';
import '../provider/timesheet_list_provider.dart';
import 'timesheet_card.dart';
import 'timesheet_shimmer.dart';

class TimesheetListBody extends StatelessWidget {
  final VoidCallback clearSearch;

  const TimesheetListBody({super.key, required this.clearSearch});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<TimesheetListProvider>();

    Future<void> onRefresh() async {
      await p.refreshAndClearSearch();
      clearSearch();
    }

    if (p.isLoading) return TimesheetShimmerList(isDark: isDark);

    if (p.moduleUnavailable) {
      return RefreshIndicator(
        color: primaryColor,
        onRefresh: onRefresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.7,
            child: EmptyState(
              lottieAsset: 'assets/lotties/empty ghost.json',
              title: 'Timesheets Not Available',
              subtitle: TimesheetAvailabilityService.unavailableMessage,
            ),
          ),
        ),
      );
    }

    if (p.error != null) {
      return CommonErrorWidget(
        title: 'Failed to Load Timesheets',
        message: p.error!,
        onRetry: () => p.refresh(),
      );
    }

    if (p.entries.isEmpty) {
      final hasFilter =
          p.hasActiveFilter || p.search.isNotEmpty || p.groupBy != TimesheetGroupBy.none;
      return RefreshIndicator(
        color: primaryColor,
        onRefresh: onRefresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: MediaQuery.of(context).size.height * 0.7,
            child: EmptyState(
              lottieAsset: 'assets/lotties/empty ghost.json',
              title: 'No Timesheets Found',
              subtitle: hasFilter
                  ? 'No entries match your current filter'
                  : 'You have no timesheet entries yet',
              actionLabel: hasFilter ? 'Clear Filter' : 'Retry',
              onAction: hasFilter
                  ? () async {
                      await p.clearFilters();
                      clearSearch();
                    }
                  : () => p.refresh(),
            ),
          ),
        ),
      );
    }

    if (p.groupBy != TimesheetGroupBy.none) {
      return RefreshIndicator(
        color: primaryColor,
        onRefresh: onRefresh,
        child: _GroupedList(
          grouped: p.grouped,
          isDark: isDark,
          onChanged: () => p.refresh(),
        ),
      );
    }

    return RefreshIndicator(
      color: primaryColor,
      onRefresh: onRefresh,
      child: _FlatList(entries: p.entries, isDark: isDark),
    );
  }
}

class _FlatList extends StatelessWidget {
  final List<TimesheetEntry> entries;
  final bool isDark;

  const _FlatList({required this.entries, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: entries.length,
      separatorBuilder: (ctx, i) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) => FadeSlideIn(
        index: i,
        child: TimesheetCard(
          entry: entries[i],
          isDark: isDark,
          onChanged: () => context.read<TimesheetListProvider>().refresh(),
        ),
      ),
    );
  }
}

class _GroupedList extends StatefulWidget {
  final Map<String, List<TimesheetEntry>> grouped;
  final bool isDark;
  final VoidCallback onChanged;

  const _GroupedList({
    required this.grouped,
    required this.isDark,
    required this.onChanged,
  });

  @override
  State<_GroupedList> createState() => _GroupedListState();
}

class _GroupedListState extends State<_GroupedList> {
  final Map<String, bool> _expandedGroups = {};

  bool get _allExpanded =>
      widget.grouped.keys.every((key) => _expandedGroups[key] ?? true);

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
          final entries = widget.grouped[key]!;
          final isExpanded = _expandedGroups[key] ?? true;

          final groupHours = entries.fold(0.0, (s, e) => s + e.hours);
          final groupTotalMinutes = (groupHours * 60).round();
          final h = groupTotalMinutes ~/ 60;
          final m = groupTotalMinutes % 60;
          final hoursLabel =
              h > 0 ? (m > 0 ? '${h}h ${m}m' : '${h}h') : '${m}m';

          return AppGroupExpansionTile(
            label: key,
            count: entries.length,
            itemLabel: 'entry',
            isDark: widget.isDark,
            isExpanded: isExpanded,
            icon: HugeIcons.strokeRoundedHourglass,
            extraTrailing: Text(
              hoursLabel,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: primaryColor,
              ),
            ),
            onToggle: () {
              setState(() {
                _expandedGroups[key] = !isExpanded;
              });
            },
            children: entries.map((entry) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TimesheetCard(
                  entry: entry,
                  isDark: widget.isDark,
                  onChanged: widget.onChanged,
                ),
              );
            }).toList(),
          );
        }),
      ],
    );
  }
}

