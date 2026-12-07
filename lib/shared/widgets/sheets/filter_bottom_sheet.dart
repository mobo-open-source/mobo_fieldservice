import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// A titled group of filter chips within [FilterBottomSheet]'s Filter tab.
/// Pass a single section with no [title] for a flat (ungrouped) chip list.
class FilterSection<F> {
  /// Optional heading shown above the section's chips.
  final String? title;
  /// Filter values paired with the labels shown on their chips.
  final List<(F value, String label)> items;
  /// Creates a section from [items], optionally headed by [title].
  const FilterSection(this.items, {this.title});
}

/// A single radio option within [FilterBottomSheet]'s Group By tab.
/// Include a "None" entry as the first item if the caller supports it —
/// the sheet renders whatever list it's given, in order.
class GroupByOption<G> {
  /// Value reported as the group-by selection when this option is chosen.
  final G value;
  /// Primary text of the radio row.
  final String label;
  /// Secondary description shown under the label.
  final String subtitle;
  /// Creates an option with its [value], display [label] and [subtitle].
  const GroupByOption(this.value, this.label, this.subtitle);
}

/// Shared "Filter & Group By" bottom sheet shell — handle, header, Filter/
/// Group By tabs, active-filter chips, radio group-by list, and a Clear
/// All/Apply footer. Extracted from three near-identical per-feature
/// implementations (tasks, timesheet, employees).
///
/// The sheet only tracks selection state (a `Set` of F for filters, a
/// single G for group-by); callers own their own filter enums, provider
/// wiring, and what "apply"/"clear" actually does.
class FilterBottomSheet<F, G> extends StatefulWidget {
  /// Sections of filter chips shown on the Filter tab.
  final List<FilterSection<F>> filterSections;
  /// Filters that start out selected when the sheet opens.
  final Set<F> initialSelected;
  /// Label for the filters tab. Currently stored but not read by the sheet,
  /// which always titles the tab "Filter".
  final String filterTabLabel;

  /// If false, selecting a filter chip replaces the current selection
  /// instead of toggling it on top of others (radio-like via chips) — use
  /// for filters where only one value makes sense at a time.
  final bool allowMultipleFilters;

  /// Radio options shown on the Group By tab, in display order.
  final List<GroupByOption<G>> groupByOptions;
  /// Group-by value that starts out selected.
  final G initialGroupBy;

  /// Called with the chosen filters and group-by after the sheet closes via Apply.
  final Future<void> Function(Set<F> selectedFilters, G groupBy) onApply;
  /// Called after the sheet closes via Clear All; the caller resets its own state.
  final Future<void> Function() onClearAll;

  /// True when hosted inside a centered [Dialog] (landscape) instead of
  /// being slid up from the bottom edge (portrait) — swaps the "drag to
  /// dismiss from the bottom" chrome (handle, top-only rounding, a height
  /// pinned to the full screen) for a self-contained card that looks right
  /// floating in the middle of a short, wide landscape screen.
  final bool isDialog;

  /// Creates the sheet; see [show] to display it.
  const FilterBottomSheet({
    super.key,
    required this.filterSections,
    required this.initialSelected,
    required this.groupByOptions,
    required this.initialGroupBy,
    required this.onApply,
    required this.onClearAll,
    this.allowMultipleFilters = true,
    this.filterTabLabel = 'Filters',
    this.isDialog = false,
  });

  /// Shows this sheet, adapting its presentation to the current
  /// orientation: a bottom sheet in portrait (unchanged), a centered
  /// dialog in landscape — where a full-height sheet sliding up from the
  /// bottom edge would eat almost the entire (short) screen height while
  /// leaving most of the (wide) screen unused.
  static Future<void> show<F, G>(
    BuildContext context, {
    required List<FilterSection<F>> filterSections,
    required Set<F> initialSelected,
    required List<GroupByOption<G>> groupByOptions,
    required G initialGroupBy,
    required Future<void> Function(Set<F> selectedFilters, G groupBy) onApply,
    required Future<void> Function() onClearAll,
    bool allowMultipleFilters = true,
    String filterTabLabel = 'Filters',
  }) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    Widget sheet(bool isDialog) => FilterBottomSheet<F, G>(
          filterSections: filterSections,
          initialSelected: initialSelected,
          groupByOptions: groupByOptions,
          initialGroupBy: initialGroupBy,
          onApply: onApply,
          onClearAll: onClearAll,
          allowMultipleFilters: allowMultipleFilters,
          filterTabLabel: filterTabLabel,
          isDialog: isDialog,
        );

    if (isLandscape) {
      return showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 56,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: sheet(true),
          ),
        ),
      );
    }

    return showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet(false),
    );
  }

  @override
  State<FilterBottomSheet<F, G>> createState() =>
      _FilterBottomSheetState<F, G>();
}

/// State for [FilterBottomSheet]; holds the working selection until Apply or Clear All.
class _FilterBottomSheetState<F, G> extends State<FilterBottomSheet<F, G>>
    with TickerProviderStateMixin {
  /// Controls the Filter / Group By tabs.
  late final TabController _tabController;
  /// Working copy of the selected filters, initialised from the widget.
  late Set<F> _selected;
  /// Working copy of the selected group-by option.
  late G _groupBy;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() => setState(() {}));
    _selected = {...widget.initialSelected};
    _groupBy = widget.initialGroupBy;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  /// Selects or deselects [value]; in single-select mode it replaces the selection.
  void _toggle(F value) {
    setState(() {
      if (widget.allowMultipleFilters) {
        _selected.contains(value)
            ? _selected.remove(value)
            : _selected.add(value);
      } else {
        _selected = {value};
      }
    });
  }

  /// Closes the sheet, then reports the selection through [FilterBottomSheet.onApply].
  ///
  /// The callback runs in a microtask so it executes after the route has popped.
  void _apply() {
    Navigator.pop(context);
    Future.microtask(() => widget.onApply(_selected, _groupBy));
  }

  /// Closes the sheet, then invokes [FilterBottomSheet.onClearAll] in a microtask.
  void _clearAll() {
    Navigator.pop(context);
    Future.microtask(() => widget.onClearAll());
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenHeight = MediaQuery.of(context).size.height;
    final height = widget.isDialog
        ? (screenHeight * 0.85).clamp(360.0, 560.0)
        : screenHeight * 0.8;
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey[50],
        borderRadius: widget.isDialog
            ? BorderRadius.circular(20)
            : const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.isDialog) _buildHandle(isDark),
          _buildHeader(isDark),
          _buildTabBar(isDark),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildFilterTab(isDark),
                _buildGroupByTab(isDark),
              ],
            ),
          ),
          _buildBottomActions(isDark),
        ],
      ),
    );
  }

  /// Builds the drag handle shown at the top of the bottom-sheet presentation.
  Widget _buildHandle(bool isDark) {
    return Container(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[700] : Colors.grey[300],
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  /// Builds the title row with a close button.
  Widget _buildHeader(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Filter & Group By',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close, color: isDark ? Colors.white70 : Colors.black54),
            splashRadius: 20,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          ),
        ],
      ),
    );
  }

  /// Builds the pill-style Filter / Group By tab selector.
  Widget _buildTabBar(bool isDark) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[900] : Colors.grey[100],
        borderRadius: BorderRadius.circular(12),
      ),
      child: TabBar(
        controller: _tabController,
        indicator: BoxDecoration(
          color: primaryColor,
          borderRadius: BorderRadius.circular(10),
        ),
        indicatorPadding: const EdgeInsets.all(4),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelColor: Colors.white,
        unselectedLabelColor: isDark ? Colors.grey[500] : Colors.grey[600],
        labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        tabs: const [
          Tab(height: 48, text: 'Filter'),
          Tab(height: 48, text: 'Group By'),
        ],
        onTap: (_) => setState(() {}),
      ),
    );
  }

  /// Builds the Filter tab: an Active Filters summary (multi-select only) and the chip sections.
  Widget _buildFilterTab(bool isDark) {
    // For single-select filters the chosen chip is already highlighted
    // within its own section, so a redundant top summary is skipped —
    // it would also need to treat whichever value means "no filter" (e.g.
    // an "All" option) as not-really-active, which isn't generic here.
    final allItems = widget.filterSections.expand((s) => s.items).toList();
    final active = widget.allowMultipleFilters
        ? allItems.where((e) => _selected.contains(e.$1)).toList()
        : <(F, String)>[];
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (active.isNotEmpty) ...[
            Text('Active Filters',
                style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600, color: primaryColor)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: active
                  .map((e) => _buildActiveChip(e.$2, isDark, () => _toggle(e.$1)))
                  .toList(),
            ),
            const SizedBox(height: 4),
          ],
          ...widget.filterSections.map((section) => _buildSection(section, isDark)),
        ],
      ),
    );
  }

  /// Builds a removable chip for a selected filter; tapping its close icon calls [onRemove].
  Widget _buildActiveChip(String label, bool isDark, VoidCallback onRemove) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: primaryColor.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: primaryColor, fontWeight: FontWeight.w500)),
          const SizedBox(width: 6),
          GestureDetector(onTap: onRemove, child: Icon(Icons.close, size: 14, color: primaryColor)),
        ],
      ),
    );
  }

  /// Builds one filter section: optional title plus its selectable chips.
  Widget _buildSection(FilterSection<F> section, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (section.title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 24, 0, 12),
            child: Text(section.title!,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.grey[400] : Colors.grey[600])),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: section.items.map((e) {
            final selected = _selected.contains(e.$1);
            return ChoiceChip(
              label: Text(
                e.$2,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? Colors.white : (isDark ? Colors.grey[300] : Colors.black87),
                ),
              ),
              selected: selected,
              selectedColor: primaryColor,
              backgroundColor: primaryColor.withValues(alpha: 0.08),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: selected ? primaryColor : (isDark ? Colors.grey[800]! : Colors.grey[300]!)),
              ),
              onSelected: (_) => _toggle(e.$1),
              showCheckmark: false,
            );
          }).toList(),
        ),
      ],
    );
  }

  /// Builds the Group By tab with a radio list.
  ///
  /// A divider follows the first option, which callers usually use for "None".
  Widget _buildGroupByTab(bool isDark) {
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Group by',
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.grey[800])),
          const SizedBox(height: 16),
          for (var i = 0; i < widget.groupByOptions.length; i++) ...[
            _buildGroupByTile(widget.groupByOptions[i], isDark),
            if (i == 0) ...[
              const SizedBox(height: 8),
              Divider(color: isDark ? Colors.grey[800] : Colors.grey[200]),
            ],
          ],
        ],
      ),
    );
  }

  /// Builds the radio row for a single group-by [option].
  Widget _buildGroupByTile(GroupByOption<G> option, bool isDark) {
    return RadioListTile<G>(
      title: Text(option.label,
          style: TextStyle(
              color: isDark ? Colors.white : Colors.black87,
              fontWeight: FontWeight.w500)),
      subtitle: Text(option.subtitle,
          style: TextStyle(color: isDark ? Colors.grey[500] : Colors.grey[600], fontSize: 12)),
      value: option.value,
      groupValue: _groupBy,
      onChanged: (v) => setState(() => _groupBy = v as G),
      activeColor: primaryColor,
      contentPadding: EdgeInsets.zero,
    );
  }

  /// Builds the footer with the Clear All and Apply buttons.
  Widget _buildBottomActions(bool isDark) {
    final bottomInset =
        widget.isDialog ? 0.0 : MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.only(left: 20, right: 20, top: 20, bottom: 20 + bottomInset),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey[50],
        border: Border(top: BorderSide(color: isDark ? Colors.grey[800]! : Colors.grey[200]!, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton(
                onPressed: _clearAll,
                style: OutlinedButton.styleFrom(
                  foregroundColor: primaryColor,
                  side: const BorderSide(color: primaryColor, width: 1.5),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Clear All', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 16)),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: _apply,
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
