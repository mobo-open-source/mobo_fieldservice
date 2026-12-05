import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:dropdown_search/dropdown_search.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Labelled multi-select dropdown for choosing tags (or any records) from a list
/// of Odoo-style maps.
///
/// Each item is a map with at least an `id` and a `name` key. Selected items
/// are shown as removable chips in the field (the first two, then "+N more")
/// and the popup lists them first with checkboxes, a search box, "Clear All"
/// and "Done" actions. [onSelectionChanged] receives the full updated list
/// whenever the selection changes.
class MultiSelectTagsDropdown extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final List<Map<String, dynamic>> initialValue;
  final void Function(List<Map<String, dynamic>>) onSelectionChanged;
  final String hintText;
  final String title;
  final String? label;
  final bool? isDark;
  final bool isRequired;

  const MultiSelectTagsDropdown({
    super.key,
    required this.items,
    required this.initialValue,
    required this.onSelectionChanged,
    this.hintText = 'Select Tags',
    this.title = 'Select Tags',
    this.label,
    this.isDark,
    this.isRequired = false,
  });

  @override
  State<MultiSelectTagsDropdown> createState() =>
      _MultiSelectTagsDropdownState();
}

/// State for [MultiSelectTagsDropdown]; holds the current selection and the
/// search controller shared by the popup.
class _MultiSelectTagsDropdownState extends State<MultiSelectTagsDropdown> {
  /// Selected-tag colours in dark mode (as the CRM's `darkActiveFill` /
  /// `darkActiveText`): a deep Mobo box with Mobo text lightened to stay
  /// readable on it.
  static final Color _darkTagFill = Color.alphaBlend(
    AppColors.primary.withValues(alpha: 0.3),
    AppColors.surfaceDark,
  );
  /// Text and icon colour of selected-tag chips in dark mode (lightened primary).
  static final Color _darkTagText =
      HSLColor.fromColor(AppColors.primary).withLightness(0.62).toColor();

  late List<Map<String, dynamic>> _selectedItems;
  final _key = GlobalKey<DropdownSearchState<Map<String, dynamic>>>();
  final _searchController = TextEditingController();

  /// Seeds the selection from [MultiSelectTagsDropdown.initialValue].
  @override
  void initState() {
    super.initState();
    _selectedItems = List.from(widget.initialValue);
  }

  /// Replaces the selection when the parent passes a different initial value.
  @override
  void didUpdateWidget(MultiSelectTagsDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue) {
      setState(() => _selectedItems = List.from(widget.initialValue));
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Whether [a] and [b] are the same record, compared by their `id`.
  bool _isSame(Map<String, dynamic> a, Map<String, dynamic> b) =>
      a['id'] == b['id'];

  /// The items with the currently selected ones moved to the front.
  List<Map<String, dynamic>> get _sortedItems => [
        ...widget.items
            .where((i) => _selectedItems.any((s) => _isSame(s, i))),
        ...widget.items
            .where((i) => !_selectedItems.any((s) => _isSame(s, i))),
      ];

  /// Builds the [DropdownSearch] multi-selection field with its chip display and
  /// custom popup, wrapped with a label when [MultiSelectTagsDropdown.label] is
  /// set.
  @override
  Widget build(BuildContext context) {
    final isDark =
        widget.isDark ?? Theme.of(context).brightness == Brightness.dark;

    const double headerH = 148;
    const double itemH = 52;
    const double maxH = 380;
    final double popupH =
        (headerH + widget.items.length * itemH).clamp(180.0, maxH);

    Widget dropdown = DropdownSearch<Map<String, dynamic>>.multiSelection(
      key: _key,
      items: _sortedItems,
      itemAsString: (item) => item['name'] ?? '',
      selectedItems: _selectedItems,
      compareFn: _isSame,
      onBeforePopupOpening: (_) async {
        _searchController.clear();
        return true;
      },
      onChanged: (items) {
        setState(() => _selectedItems = items);
        widget.onSelectionChanged(items);
      },

      // ── Field chip display ───────────────────────────────────────────────
      dropdownBuilder: (context, selectedItems) {
        const int maxVisible = 2;
        final visibleItems = selectedItems.take(maxVisible).toList();
        final extraCount = selectedItems.length - maxVisible;

        return Container(
          constraints: const BoxConstraints(minHeight: 32),
          alignment: Alignment.centerLeft,
          child: selectedItems.isEmpty
              ? Text(
                  widget.hintText,
                  style: TextStyle(
                    color: Colors.grey[500],
                    fontStyle: FontStyle.italic,
                    fontWeight: FontWeight.w400,
                    fontSize: 14,
                  ),
                )
              : Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ...visibleItems.map((item) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        // As the CRM tag chip: pale Mobo tint in light mode, a
                        // deep Mobo box in dark.
                        decoration: BoxDecoration(
                          color: isDark ? _darkTagFill : AppColors.primaryTint,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isDark
                                ? AppColors.primary.withValues(alpha: 0.6)
                                : AppColors.primary.withValues(alpha: 0.35),
                            width: 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              item['name'] ?? '',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: isDark ? _darkTagText : AppColors.primary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                final updated =
                                    List<Map<String, dynamic>>.from(
                                        _selectedItems)
                                      ..removeWhere((s) => _isSame(s, item));
                                setState(() => _selectedItems = updated);
                                widget.onSelectionChanged(updated);
                              },
                              child: Icon(
                                Icons.close,
                                size: 14,
                                color: isDark ? _darkTagText : AppColors.primary,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                    // As the CRM: plain Mobo text, no chip of its own, so it
                    // reads as a count rather than one more value.
                    if (extraCount > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        child: Text(
                          '+$extraCount more',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : AppColors.primary,
                          ),
                        ),
                      ),
                  ],
                ),
        );
      },

      // Thin chevron, as every other dropdown field in the app.
      dropdownButtonProps: DropdownButtonProps(
        icon: HugeIcon(
          icon: HugeIcons.strokeRoundedArrowDown01,
          size: 18,
          color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),

      // ── Field border (grey outline, primary on focus) ────────────────────
      dropdownDecoratorProps: DropDownDecoratorProps(
        dropdownSearchDecoration: InputDecoration(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          filled: true,
          fillColor: AppColors.inputFill(isDark),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: const OutlineInputBorder(
            borderRadius: BorderRadius.all(Radius.circular(12)),
            borderSide: BorderSide(color: AppColors.primary, width: 1.5),
          ),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),

      // ── Popup ────────────────────────────────────────────────────────────
      popupProps: PopupPropsMultiSelection.menu(
        // Leave nothing focused once the popup goes away.
        //
        // Popping a route makes Flutter restore focus to the page scope's
        // remembered focusedChild. If that is one of the typeahead fields,
        // it reopens its suggestion list on its own (they default to
        // showOnFocus: true) — so picking an assignee or tag and tapping
        // Done would pop a dropdown open by itself. It follows whichever
        // typeahead was focused last, which is usually Project simply
        // because it is filled first.
        //
        // The primary fix for that is in the typeahead widgets themselves,
        // which now clear the scope's memory properly on selection. This
        // stays as a safety net for the case where a typeahead was focused
        // but nothing was selected from it before opening this popup, so
        // the scope still remembers it.
        //
        // Fires on every dismissal path (Done, tapping outside, back), and
        // is deferred a frame so it runs after the pop's own focus
        // restoration rather than being undone by it.
        onDismissed: () {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            FocusManager.instance.primaryFocus?.unfocus();
          });
        },
        containerBuilder: (ctx, popupWidget) =>
            TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          builder: (context, value, child) => Opacity(
            opacity: value,
            child: Transform.translate(
              offset: Offset(0, -8 * (1 - value)),
              child: Transform.scale(
                scale: 0.96 + 0.04 * value,
                alignment: Alignment.topCenter,
                child: child,
              ),
            ),
          ),
          child: popupWidget,
        ),
        showSearchBox: false,
        searchFieldProps: TextFieldProps(controller: _searchController),
        showSelectedItems: true,
        menuProps: MenuProps(
          backgroundColor:
              isDark ? AppColors.dialogDark : Colors.white,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        constraints: BoxConstraints(maxHeight: popupH),
        onItemAdded: (selectedItems, _) {
          final updated = List<Map<String, dynamic>>.from(selectedItems);
          setState(() => _selectedItems = updated);
          widget.onSelectionChanged(updated);
        },
        onItemRemoved: (selectedItems, _) {
          final updated = List<Map<String, dynamic>>.from(selectedItems);
          setState(() => _selectedItems = updated);
          widget.onSelectionChanged(updated);
        },
        validationWidgetBuilder: (context, _) => const SizedBox.shrink(),

        // ── Popup header: title + search + Done ──────────────────────────
        title: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: isDark
                    ? Colors.grey[700]!
                    : const Color(0xFFE0E0E0),
                width: 0.8,
              ),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Text(
                  widget.title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                  controller: _searchController,
                  style: TextStyle(
                    color: isDark
                        ? Colors.white
                        : const Color(0xFF1E1E1E),
                    fontWeight: FontWeight.w400,
                    fontSize: 14,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Search...',
                    hintStyle:
                        TextStyle(color: Colors.grey[400], fontSize: 14),
                    filled: true,
                    fillColor: isDark
                        ? AppColors.searchDark
                        : const Color(0xFFF3F4F6),
                    prefixIcon: Icon(
                      Icons.search,
                      size: 20,
                      color: isDark
                          ? Colors.grey[400]
                          : Colors.grey[600],
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GestureDetector(
                      onTap: _selectedItems.isEmpty
                          ? null
                          : () {
                              // The open popup keeps its own internal
                              // selection copy (seeded once when it opened),
                              // separate from this field's state — clearing
                              // here can't un-check its already-rendered
                              // checkboxes. Close it too so the field and
                              // popup can never disagree; reopening shows
                              // the now-empty selection correctly.
                              _key.currentState?.clear();
                              _searchController.clear();
                              _key.currentState?.closeDropDownSearch();
                            },
                      child: Text(
                        'Clear All',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _selectedItems.isEmpty
                              ? Colors.grey[400]
                              : (isDark ? Colors.white70 : Colors.black54),
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        _searchController.clear();
                        _key.currentState?.closeDropDownSearch();
                      },
                      child: const Text(
                        'Done',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        selectionWidget: (context, item, isSelected) =>
            const SizedBox.shrink(),

        // ── Item row: text left, primary checkbox right ───────────────────
        itemBuilder: (context, item, isSelected) {
          final index = _sortedItems.indexOf(item);
          final delay = (index < 0 ? 0 : index) * 30;
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.0, end: 1.0),
            duration: Duration(milliseconds: 160 + delay),
            curve: Curves.easeOut,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, 10 * (1 - value)),
                child: child,
              ),
            ),
            child: Container(
              color: Colors.transparent,
              padding: const EdgeInsets.only(
                  left: 16, right: 4, top: 4, bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item['name'] ?? '',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.normal,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  Checkbox(
                    value: isSelected,
                    onChanged: null,
                    checkColor: Colors.white,
                    fillColor:
                        WidgetStateProperty.resolveWith<Color>(
                      (states) =>
                          states.contains(WidgetState.selected)
                              ? AppColors.primary
                              : Colors.transparent,
                    ),
                    side: const BorderSide(
                      color: AppColors.primary,
                      width: 1.5,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (widget.label == null) return dropdown;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: widget.label,
            style: GoogleFonts.manrope(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: isDark ? Colors.white70 : const Color(0xFF7F7F7F),
            ),
            children: widget.isRequired
                ? const [
                    TextSpan(
                      text: ' *',
                      style: TextStyle(
                        color: AppColors.error,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ]
                : null,
          ),
        ),
        const SizedBox(height: 8),
        dropdown,
      ],
    );
  }
}
