import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Labeled single-select searchable field matching the mobo design system.
///
/// Uses `flutter_typeahead` for a search-in-field pattern — type directly
/// into the field itself instead of opening a separate popup with its own
/// search box (the older `DropdownSearch` pattern this replaces), matching
/// `ProductTypeaheadField`/`EmployeeTypeaheadField`/`CustomerTypeaheadField`.
class MoboSearchDropdownField<T> extends StatefulWidget {
  final String label;
  final bool isRequired;
  final T? selectedItem;
  final List<T> items;
  final String Function(T) displayText;
  final ValueChanged<T?> onChanged;
  final String hintText;
  final bool isDark;
  final bool isLoading;
  final Widget Function(T item)? selectedBadgeBuilder;

  const MoboSearchDropdownField({
    super.key,
    required this.label,
    required this.items,
    required this.displayText,
    required this.onChanged,
    required this.isDark,
    this.selectedItem,
    this.isRequired = false,
    this.hintText = 'Select...',
    this.isLoading = false,
    this.selectedBadgeBuilder,
  });

  @override
  State<MoboSearchDropdownField<T>> createState() =>
      _MoboSearchDropdownFieldState<T>();
}

/// State for [MoboSearchDropdownField]; owns the text controller, focus node
/// and suggestions controller, and keeps the displayed text in sync with the
/// selected item.
class _MoboSearchDropdownFieldState<T>
    extends State<MoboSearchDropdownField<T>> {
  final _ctrl = TextEditingController();
  final _focusNode = FocusNode();
  final _suggestionsController = SuggestionsController<T>();
  // Tracks whatever text is actually "valid" right now (the current
  // selection's display text, or ''), updated synchronously by _syncText
  // and onSelected. Restoring on blur from this instead of from
  // widget.selectedItem avoids a race with onSelected's own unfocus() call,
  // which fires before the parent's setState has rebuilt this widget with
  // the new selectedItem.
  String _lastValidText = '';

  /// Shows the initial selection's text and starts listening for focus changes.
  @override
  void initState() {
    super.initState();
    _syncText(widget.selectedItem);
    _focusNode.addListener(_handleFocusChange);
  }

  /// Re-syncs the displayed text when the parent supplies a different
  /// selection.
  @override
  void didUpdateWidget(MoboSearchDropdownField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedItem != oldWidget.selectedItem) {
      _syncText(widget.selectedItem);
    }
  }

  /// Restores the last valid text when the field loses focus without a new
  /// selection, and rebuilds so the badge/search-box display can swap.
  void _handleFocusChange() {
    // Field lost focus without a new selection being made (e.g. the user
    // typed to search, then tapped away) — snap back to the real value
    // instead of leaving whatever half-typed text behind.
    if (!_focusNode.hasFocus && _ctrl.text != _lastValidText) {
      _ctrl.text = _lastValidText;
    }
    // Rebuild so the field can swap between the idle badge display and the
    // real search box as focus changes (see selectedBadgeBuilder below).
    if (mounted) setState(() {});
  }

  /// Sets the field text (and the remembered valid text) to the display text of
  /// [item], or to an empty string when null.
  void _syncText(T? item) {
    final text = item != null ? widget.displayText(item) : '';
    _ctrl.text = text;
    _lastValidText = text;
  }

  /// Clears the current selection and reopens the dropdown with the full
  /// item list, instead of just leaving the field empty and closed.
  void _clearAndReopen() {
    _ctrl.clear();
    _lastValidText = '';
    widget.onChanged(null);
    _focusNode.requestFocus();
    _suggestionsController.open();
    _suggestionsController.suggestions = widget.items;
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _ctrl.dispose();
    _focusNode.dispose();
    _suggestionsController.dispose();
    super.dispose();
  }

  /// Returns the items matching [pattern] (case-insensitive substring), with the
  /// current selection first.
  ///
  /// An empty pattern, or one equal to the current selection's own text, lists
  /// every item.
  Future<List<T>> _search(String pattern) async {
    final term = pattern.trim().toLowerCase();
    final selectedText = widget.selectedItem != null
        ? widget.displayText(widget.selectedItem as T).trim().toLowerCase()
        : '';
    // Tapping a field that already has a selection re-triggers the search
    // with whatever text is currently shown — which is that same selected
    // item's own display text. Treat that the same as an empty query so it
    // shows every option (with the current pick highlighted below) instead
    // of filtering the list down to just the one item already chosen.
    final results = term.isEmpty || term == selectedText
        ? widget.items
        : widget.items
            .where((item) => widget.displayText(item).toLowerCase().contains(term))
            .toList();
    return _withSelectedFirst(results);
  }

  /// Moves the current selection to the front of the list, if present,
  /// instead of leaving it wherever it naturally falls.
  List<T> _withSelectedFirst(List<T> list) {
    final selected = widget.selectedItem;
    if (selected == null) return list;
    final index = list.indexOf(selected);
    if (index <= 0) return list;
    final reordered = List<T>.of(list);
    reordered.removeAt(index);
    reordered.insert(0, selected);
    return reordered;
  }

  /// Builds the label and the [TypeAheadField].
  ///
  /// When idle with a selection and a [MoboSearchDropdownField.selectedBadgeBuilder],
  /// the value is shown as a badge; tapping it opens the full list.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final selected = widget.selectedItem != null;
    final bgColor = AppColors.inputFill(isDark);
    final textColor = isDark ? Colors.white : Colors.black;
    final hintColor = isDark ? Colors.white38 : Colors.black38;
    final popupBg = isDark ? AppColors.dialogDark : Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(),
        const SizedBox(height: 8),
        TypeAheadField<T>(
          controller: _ctrl,
          focusNode: _focusNode,
          suggestionsController: _suggestionsController,
          // Lets the suggestions box open upward instead of being squeezed
          // into whatever sliver of room is left below the field once the
          // keyboard is up.
          autoFlipDirection: true,
          autoFlipMinHeight: 180,
          builder: (ctx, controller, focusNode) {
            final fieldDeco = BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(12),
            );

            // Idle (not focused) with a selection and a badge renderer —
            // show the value as a badge instead of plain text, matching how
            // status is displayed everywhere else in the app. Tapping it
            // hands focus to the real search field below, which then takes
            // over showing the browsable/searchable list.
            if (!focusNode.hasFocus &&
                selected &&
                widget.selectedBadgeBuilder != null) {
              return GestureDetector(
                onTap: () {
                  // Requesting focus alone grants focus but doesn't make
                  // TypeAheadField show its suggestions overlay — that only
                  // happens in response to interacting with its own
                  // rendered TextField, which doesn't exist yet while this
                  // badge is showing. Explicitly opening it (as the clear
                  // icon below already does) is what actually shows the
                  // list on this first tap.
                  focusNode.requestFocus();
                  _suggestionsController.open();
                  _suggestionsController.suggestions =
                      _withSelectedFirst(widget.items);
                },
                child: Container(
                  height: 50,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: fieldDeco,
                  child: Row(
                    children: [
                      widget.selectedBadgeBuilder!(widget.selectedItem as T),
                      const Spacer(),
                      GestureDetector(
                        onTap: _clearAndReopen,
                        child: Icon(Icons.close_rounded,
                            size: 18,
                            color: isDark ? Colors.white38 : Colors.black45),
                      ),
                    ],
                  ),
                ),
              );
            }

            return Container(
              decoration: fieldDeco,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                readOnly: widget.isLoading,
                enabled: !widget.isLoading,
                style: GoogleFonts.manrope(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: textColor,
                ),
                decoration: InputDecoration(
                  hintText: widget.isLoading ? 'Loading...' : widget.hintText,
                  hintStyle: GoogleFonts.manrope(
                    fontSize: 14,
                    color: hintColor,
                    fontStyle: FontStyle.italic,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                  border: InputBorder.none,
                  prefixIcon: widget.isLoading
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: MoboLoader(color: AppColors.primary),
                          ),
                        )
                      : null,
                  suffixIcon: selected
                      ? GestureDetector(
                          onTap: _clearAndReopen,
                          child: Icon(Icons.close_rounded,
                              size: 18,
                              color: isDark ? Colors.white38 : Colors.black45),
                        )
                      : Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Center(widthFactor: 1, heightFactor: 1, child: HugeIcon(
                              icon: HugeIcons.strokeRoundedArrowDown01,
                              size: 18,
                              color: isDark
                                  ? Colors.grey[400]!
                                  : Colors.grey[600]!)),
                        ),
                ),
              ),
            );
          },
          suggestionsCallback: _search,
          itemBuilder: (ctx, item) {
            final isSelected =
                widget.selectedItem != null && item == widget.selectedItem;
            return Container(
              color: isSelected
                  ? (isDark
                      ? AppColors.primary.withValues(alpha: 0.15)
                      : AppColors.primary.withValues(alpha: 0.08))
                  : Colors.transparent,
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.displayText(item),
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w400,
                        color: isSelected
                            ? AppColors.primary
                            : (isDark ? Colors.white : Colors.black87),
                      ),
                    ),
                  ),
                  if (isSelected)
                    const Icon(Icons.check_rounded,
                        color: AppColors.primary, size: 18),
                ],
              ),
            );
          },
          onSelected: (item) {
            final text = widget.displayText(item);
            _ctrl.text = text;
            _lastValidText = text;
            widget.onChanged(item);
            // Unfocus the FIELD, not the scope. FocusNode.unfocus() clears
            // the focused-children list of its *enclosing* scope, so calling
            // it on the page's own FocusScopeNode (as
            // `FocusScope.of(context).unfocus()` does) clears the parent's
            // list and leaves this page scope still remembering this field
            // as its focusedChild. Every later modal pop — a picker popup, a
            // date picker, a dialog — then restores focus here, and because
            // TypeAheadField defaults to showOnFocus: true, the suggestion
            // list springs open on its own. Unfocusing the node itself
            // clears the right list, so there is nothing to restore.
            FocusManager.instance.primaryFocus?.unfocus();
          },
          emptyBuilder: (_) => Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'No data found',
              style: GoogleFonts.manrope(fontSize: 13, color: Colors.grey[500]),
            ),
          ),
          decorationBuilder: (ctx, child) => Material(
            type: MaterialType.card,
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            color: popupBg,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260),
              child: child,
            ),
          ),
        ),
      ],
    );
  }

  /// Builds the field label, followed by a red asterisk when required.
  Widget _buildLabel() {
    return Text.rich(
      TextSpan(
        text: widget.label,
        style: GoogleFonts.manrope(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: widget.isDark ? Colors.white70 : const Color(0xFF7F7F7F),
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
    );
  }
}
