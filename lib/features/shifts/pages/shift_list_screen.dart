import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/animations/animations.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../../shared/widgets/filters/filter_status_row.dart';
import '../../../shared/widgets/group_by/app_group_expansion_tile.dart';
import '../../../shared/widgets/group_by/group_expansion_header.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../model/shift_model.dart';
import '../provider/shift_list_provider.dart';
import '../widgets/shift_card.dart';
import '../widgets/shift_filter_sheet.dart';

/// Odoo 20: the Task tab lists shifts (`planning.slot`), like Odoo's own
/// Field Service / Planning lists -- scheduled shifts, newest first.
class ShiftListScreen extends StatefulWidget {
  const ShiftListScreen({super.key});

  @override
  State<ShiftListScreen> createState() => _ShiftListScreenState();
}

/// State for [ShiftListScreen]; triggers the first load and keeps the search box
/// in sync with the provider.
class _ShiftListScreenState extends State<ShiftListScreen> {
  /// Controller of the search bar.
  final _searchCtrl = TextEditingController();
  /// The shared list provider, kept to add and remove its listener.
  late final ShiftListProvider _provider;

  /// Subscribes to the provider and, after the first frame, loads the list (or
  /// reloads it when it was already loaded).
  @override
  void initState() {
    super.initState();
    _provider = context.read<ShiftListProvider>();
    _provider.addListener(_onProviderChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_provider.hasFetched) {
        _provider.init();
      } else {
        _provider.fetch();
      }
    });
  }

  /// After a reset (logout / account switch) the list loads again.
  void _onProviderChanged() {
    if (!_provider.hasFetched && !_provider.isLoading) {
      if (_searchCtrl.text.isNotEmpty) _searchCtrl.clear();
      _provider.init();
    }
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Builds the search bar, filter status row and the loading, error, empty,
  /// grouped or flat list body.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<ShiftListProvider>();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: MoboSearchBar(
            controller: _searchCtrl,
            hintText: 'Search shifts',
            hasActiveFilter: p.hasActiveFilter,
            onFilterTap: () => ShiftFilterSheet.show(context),
            onChanged: p.setSearch,
          ),
        ),
        FilterStatusRow(
          filterCount: p.filterCount,
          groupByLabel: p.groupBy == ShiftGroupBy.none ? null : p.groupBy.label,
          isDark: isDark,
          paginationText: p.paginationText,
          canPrev: p.groupBy == ShiftGroupBy.none && p.canGoPrev,
          canNext: p.groupBy == ShiftGroupBy.none && p.canGoNext,
          onPrev: p.prevPage,
          onNext: p.nextPage,
          hasMultiplePages: p.groupBy == ShiftGroupBy.none && p.totalPages > 1,
          hasRecords: p.total > 0,
        ),
        Expanded(
          child: SmoothSwitcher(
            stateKey: p.isLoading
                ? 'loading'
                : p.error != null
                ? 'error'
                : p.shifts.isEmpty
                ? 'empty'
                : 'content-${p.page}-${p.groupBy.name}',
            child: _body(context, p, isDark),
          ),
        ),
      ],
    );
  }

  /// Chooses the body for the provider's state: shimmer while loading, error view,
  /// empty state, grouped list or the plain paged list (all with pull-to-refresh).
  Widget _body(BuildContext context, ShiftListProvider p, bool isDark) {
    if (p.isLoading) return _ShiftShimmerList(isDark: isDark);

    if (p.error != null) {
      return CommonErrorWidget.forError(
        title: 'Failed to Load Shifts',
        error: p.error!,
        onRetry: p.refresh,
      );
    }

    if (p.shifts.isEmpty) {
      final filtered = p.filterCount > 0 || p.search.isNotEmpty;
      return EmptyState(
        lottieAsset: 'assets/lotties/empty ghost.json',
        title: 'No Shifts Found',
        subtitle: filtered
            ? 'No shifts match your current filter'
            : 'There are no scheduled shifts yet',
        isFiltered: filtered,
        actionLabel: 'Retry',
        onAction: filtered ? p.clearFilters : p.refresh,
      );
    }

    if (p.groupBy != ShiftGroupBy.none) {
      return RefreshIndicator(
        color: AppColors.primary,
        onRefresh: p.refresh,
        // Keyed by the grouping, so a new grouping starts fully expanded.
        child: _GroupedShiftList(
          key: ValueKey(p.groupBy),
          grouped: p.grouped,
          groupBy: p.groupBy,
          isDark: isDark,
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: p.refresh,
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        // 88px clears the floating "+" button.
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
        itemCount: p.shifts.length,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: FadeSlideIn(
            index: i,
            child: ShiftCard(shift: p.shifts[i], isDark: isDark),
          ),
        ),
      ),
    );
  }
}

/// The grouped list, laid out like the Timesheet and Task lists: a
/// "N groups" bar with Expand All / Collapse All, then one collapsible card
/// per group (name, shift count, total allocated time) holding its shifts.
class _GroupedShiftList extends StatefulWidget {
  /// Shifts keyed by group heading, in display order.
  final Map<String, List<ShiftModel>> grouped;
  /// Grouping in use; picks the group icon.
  final ShiftGroupBy groupBy;
  /// Whether the dark theme is active.
  final bool isDark;

  const _GroupedShiftList({
    super.key,
    required this.grouped,
    required this.groupBy,
    required this.isDark,
  });

  @override
  State<_GroupedShiftList> createState() => _GroupedShiftListState();
}

/// State for [_GroupedShiftList]; remembers which groups are expanded.
class _GroupedShiftListState extends State<_GroupedShiftList> {
  /// Collapsed / expanded per group; a group not in here is expanded. A
  /// background refresh (after an edit, publish, ...) keeps it, so a group
  /// stays as the user left it; a new page or grouping starts expanded.
  final Map<String, bool> _expanded = {};

  /// Whether the group [key] is expanded; groups default to expanded.
  bool _isExpanded(String key) => _expanded[key] ?? true;

  /// Expands or collapses every group (Expand All / Collapse All).
  void _setAll(bool expanded) => setState(() {
    for (final key in widget.grouped.keys) {
      _expanded[key] = expanded;
    }
  });

  /// Icon for the group headers according to the grouping.
  dynamic get _icon => switch (widget.groupBy) {
    ShiftGroupBy.day => HugeIcons.strokeRoundedCalendar03,
    ShiftGroupBy.status => HugeIcons.strokeRoundedTaskDone01,
    ShiftGroupBy.project => HugeIcons.strokeRoundedFolder01,
    ShiftGroupBy.none => HugeIcons.strokeRoundedTask01,
  };

  /// Builds the groups header bar followed by one collapsible card per group.
  @override
  Widget build(BuildContext context) {
    final keys = widget.grouped.keys.toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      // 88px clears the floating "+" button.
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 88),
      children: [
        GroupExpansionHeader(
          groupCount: keys.length,
          allExpanded: keys.every(_isExpanded),
          anyExpanded: keys.any(_isExpanded),
          isDark: widget.isDark,
          onExpandAll: () => _setAll(true),
          onCollapseAll: () => _setAll(false),
        ),
        for (final key in keys)
          _group(key, widget.grouped[key]!),
      ],
    );
  }

  /// Builds the collapsible card for one group, showing its shift count and total
  /// allocated hours.
  Widget _group(String key, List<ShiftModel> shifts) {
    final expanded = _isExpanded(key);
    final hours = shifts.fold<double>(0, (sum, s) => sum + s.allocatedHours);
    return AppGroupExpansionTile(
      label: key,
      count: shifts.length,
      itemLabel: 'shift',
      isDark: widget.isDark,
      isExpanded: expanded,
      icon: _icon,
      extraTrailing: Text(
        ShiftModel.formatHours(hours),
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: AppColors.primary,
        ),
      ),
      onToggle: () => setState(() => _expanded[key] = !expanded),
      children: [
        for (final shift in shifts)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ShiftCard(shift: shift, isDark: widget.isDark),
          ),
      ],
    );
  }
}

/// Card-shaped skeletons with the card's own radius, so loading and loaded
/// don't jump.
class _ShiftShimmerList extends StatelessWidget {
  /// Whether the dark theme is active.
  final bool isDark;
  const _ShiftShimmerList({required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: isDark ? Colors.grey[800]! : Colors.grey[300]!,
      highlightColor: isDark ? Colors.grey[700]! : Colors.grey[100]!,
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        itemCount: 6,
        itemBuilder: (_, _) => Container(
          height: 132,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }
}
