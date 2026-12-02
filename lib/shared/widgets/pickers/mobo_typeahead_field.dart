import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';

import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Generic single-select search-in-field picker shared by every typeahead
/// dropdown in the app (customer, employee, product, task, etc.) — extracted
/// so the controller/focus/suggestions-controller plumbing, "tap a filled
/// field to browse everything" behavior, and blur-revert safety net aren't
/// duplicated per picker. Callers keep full control of how each option (and
/// the selected value's leading avatar/icon) is rendered.
class MoboTypeaheadField<T> extends StatefulWidget {
  final T? selectedItem;
  final ValueChanged<T?> onChanged;
  final Future<List<T>> Function(String pattern) suggestionsCallback;
  final String Function(T) displayText;
  final Widget Function(BuildContext context, T item) itemBuilder;
  final Widget Function(T item)? selectedLeadingBuilder;
  final Widget? unselectedLeadingIcon;
  final bool isDark;
  final String hintText;
  final String emptyText;
  final double popupMaxHeight;
  final bool isLoading;
  final bool Function(T a, T b)? compareFn;

  /// Outlined (transparent + border) instead of the default filled look.
  final bool outlined;

  const MoboTypeaheadField({
    super.key,
    required this.selectedItem,
    required this.onChanged,
    required this.suggestionsCallback,
    required this.displayText,
    required this.itemBuilder,
    required this.isDark,
    this.selectedLeadingBuilder,
    this.unselectedLeadingIcon,
    this.hintText = 'Search...',
    this.emptyText = 'No results found',
    this.popupMaxHeight = 260,
    this.isLoading = false,
    this.compareFn,
    this.outlined = false,
  });

  @override
  State<MoboTypeaheadField<T>> createState() => _MoboTypeaheadFieldState<T>();
}

/// State for [MoboTypeaheadField]; owns the text, focus and suggestions
/// controllers and keeps the displayed text in sync with the selected item.
class _MoboTypeaheadFieldState<T> extends State<MoboTypeaheadField<T>> {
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
  // Caches the last "show everything" fetch (empty query) so that
  // re-tapping an already-filled field doesn't re-run a network round trip
  // every single time — before the field became tappable-while-filled,
  // this fetch only ever happened once per screen; now it can fire on every
  // tap, which is exactly what makes large, remote-backed dropdowns
  // (customers, products) feel laggy to open. Cleared/refreshed whenever
  // the clear (×) button explicitly asks for a fresh list.
  List<T>? _cachedFullList;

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
  void didUpdateWidget(MoboTypeaheadField<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedItem != oldWidget.selectedItem) {
      _syncText(widget.selectedItem);
    }
  }

  /// Restores the last valid text when the field loses focus without a new
  /// selection having been made.
  void _handleFocusChange() {
    // Field lost focus without a new selection being made (e.g. the user
    // typed to search, then tapped away) — snap back to the real value
    // instead of leaving whatever half-typed text behind.
    if (!_focusNode.hasFocus && _ctrl.text != _lastValidText) {
      _ctrl.text = _lastValidText;
    }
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
  Future<void> _clearAndReopen() async {
    _ctrl.clear();
    _lastValidText = '';
    widget.onChanged(null);
    _focusNode.requestFocus();
    _suggestionsController.open();
    _suggestionsController.isLoading = true;
    final list = await widget.suggestionsCallback('');
    _cachedFullList = list;
    if (!mounted) return;
    _suggestionsController.suggestions = list;
    _suggestionsController.isLoading = false;
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _ctrl.dispose();
    _focusNode.dispose();
    _suggestionsController.dispose();
    super.dispose();
  }

  /// Returns the suggestions for [pattern] with the current selection first.
  ///
  /// A pattern equal to the selected item's own text means the user merely
  /// tapped the filled field, so the cached full list (fetched once with an
  /// empty query) is returned instead of a filtered one.
  Future<List<T>> _search(String pattern) async {
    final term = pattern.trim().toLowerCase();
    final selectedText = widget.selectedItem != null
        ? widget.displayText(widget.selectedItem as T).trim().toLowerCase()
        : '';
    // Tapping a field that already has a selection re-triggers the search
    // with whatever text is currently shown — that same selected item's own
    // display text. Treat that the same as an empty query so it shows every
    // option instead of filtering down to just the one item already chosen.
    if (term == selectedText) {
      final cached = _cachedFullList ??= await widget.suggestionsCallback('');
      return _withSelectedFirst(cached);
    }
    final results = await widget.suggestionsCallback(pattern.trim());
    return _withSelectedFirst(results);
  }

  /// Whether [a] and [b] are the same item, using [MoboTypeaheadField.compareFn]
  /// when provided and `==` otherwise.
  bool _isSameItem(T a, T b) =>
      widget.compareFn != null ? widget.compareFn!(a, b) : a == b;

  /// Moves the current selection to the front of the list, if present,
  /// instead of leaving it wherever it naturally falls. Uses
  /// [MoboTypeaheadField.compareFn] rather than plain `==` when supplied —
  /// remote-fetched items (e.g. customers re-fetched from the server) come
  /// back as brand-new object instances each time, so reference equality
  /// never matches the previously-selected one even though it's the same
  /// record.
  List<T> _withSelectedFirst(List<T> list) {
    final selected = widget.selectedItem;
    if (selected == null) return list;
    final index = list.indexWhere((item) => _isSameItem(item, selected));
    if (index <= 0) return list;
    final reordered = List<T>.of(list);
    reordered.removeAt(index);
    reordered.insert(0, selected);
    return reordered;
  }

  /// Borderless rounded input border used for every field state.
  static final OutlineInputBorder _noBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide.none,
  );

  /// Builds the [TypeAheadField] inside a rounded filled (or outlined) container,
  /// with a loading prefix, a leading icon or avatar, a clear button when an
  /// item is selected, and a styled suggestions popup.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final selected = widget.selectedItem != null;

    return TypeAheadField<T>(
      controller: _ctrl,
      focusNode: _focusNode,
      suggestionsController: _suggestionsController,
      // Lets the suggestions box open upward instead of being squeezed
      // into whatever sliver of room is left below the field once the
      // keyboard is up.
      autoFlipDirection: true,
      autoFlipMinHeight: 180,
      builder: (ctx, controller, focusNode) => Container(
        decoration: BoxDecoration(
          color: widget.outlined
              ? Colors.transparent
              : (isDark ? AppColors.inputFillDark : AppColors.inputFillLight),
          borderRadius: BorderRadius.circular(12),
          border: widget.outlined
              ? Border.all(
                  color: isDark ? Colors.white24 : Colors.black26,
                  width: 1.2,
                )
              : null,
        ),
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          readOnly: widget.isLoading,
          enabled: !widget.isLoading,
          style: TextStyle(
            fontSize: 14,
            color: isDark ? Colors.white : Colors.black87,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
          decoration: InputDecoration(
            hintText: widget.isLoading ? 'Loading...' : widget.hintText,
            hintStyle: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.white54 : Colors.grey[600],
              fontStyle: FontStyle.italic,
            ),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            // The app theme gives every input a visible outline; this field
            // sits on its own filled container, so every state is spelled
            // out: no border at rest, the brand-colour border once focused.
            //
            // The theme also fills inputs with a square rectangle; the
            // rounded container around this field already supplies the
            // fill, so turn the theme's off or its square corners show.
            filled: false,
            border: _noBorder,
            enabledBorder: _noBorder,
            disabledBorder: _noBorder,
            errorBorder: _noBorder,
            focusedErrorBorder: _noBorder,
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: primaryColor, width: 1.5),
            ),
            prefixIcon: widget.isLoading
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: MoboLoader(color: primaryColor),
                    ),
                  )
                : (selected && widget.selectedLeadingBuilder != null
                    ? widget.selectedLeadingBuilder!(widget.selectedItem as T)
                    : (widget.unselectedLeadingIcon ??
                        Icon(Icons.search_rounded,
                            size: 17,
                            color: isDark ? Colors.white38 : Colors.black38))),
            suffixIcon: selected
                ? GestureDetector(
                    onTap: _clearAndReopen,
                    child: Icon(Icons.close_rounded,
                        size: 17,
                        color: isDark ? Colors.white38 : Colors.black45),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Center(widthFactor: 1, heightFactor: 1, child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowDown01,
                        size: 18,
                        color: isDark ? Colors.grey[400]! : Colors.grey[600]!)),
                  ),
          ),
        ),
      ),
      suggestionsCallback: _search,
      itemBuilder: (ctx, item) {
        final isSelected = widget.selectedItem != null &&
            _isSameItem(item, widget.selectedItem as T);
        return Container(
          color: isSelected
              ? (isDark
                  ? AppColors.primary.withValues(alpha: 0.12)
                  : AppColors.primary.withValues(alpha: 0.07))
              : Colors.transparent,
          child: widget.itemBuilder(ctx, item),
        );
      },
      onSelected: (item) {
        final text = widget.displayText(item);
        _ctrl.text = text;
        _lastValidText = text;
        widget.onChanged(item);
        // Unfocus the field itself rather than the scope — see the same
        // change in mobo_search_dropdown_field.dart. Unfocusing the scope
        // leaves it remembering this field, so the next modal pop restores
        // focus here and reopens the suggestion list unprompted.
        FocusManager.instance.primaryFocus?.unfocus();
      },
      loadingBuilder: (_) => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: MoboLoader(color: primaryColor),
          ),
        ),
      ),
      emptyBuilder: (_) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          widget.emptyText,
          style: TextStyle(
              fontSize: 13, color: isDark ? Colors.white54 : Colors.grey.shade600),
        ),
      ),
      decorationBuilder: (ctx, child) => Material(
        type: MaterialType.card,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: isDark ? AppColors.popupDark : Colors.white,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.popupMaxHeight),
          child: child,
        ),
      ),
    );
  }
}
