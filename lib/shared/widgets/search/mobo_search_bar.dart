import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Common search field + filter button, matching the `MoboSearchBar` widget
/// already used across the mobo app family (mobo_inventory, mobo_project /
/// timesheet) pixel-for-pixel: 48px height, 12px radius, the same soft drop
/// shadow, and a separate rounded filter button beside the field that tints
/// solid when a filter is active. Use this instead of ad-hoc per-screen
/// search bars so every list view looks and behaves the same.
class MoboSearchBar extends StatefulWidget {
  /// Controller holding the search text; its changes also refresh the clear button.
  final TextEditingController controller;
  /// Placeholder text shown while the field is empty.
  final String hintText;
  /// Called when the filter button is tapped; the button is hidden when null.
  final VoidCallback? onFilterTap;
  /// Called with the search text after typing pauses, on submit, or on clear.
  final ValueChanged<String>? onChanged;
  /// Whether the field and filter button ignore user input.
  final bool readOnly;
  /// Whether a filter is currently applied.
  final bool hasActiveFilter;
  /// Whether a thin outline is drawn around the field and filter button.
  final bool showBorder;

  const MoboSearchBar({
    super.key,
    required this.controller,
    this.hintText = 'Search...',
    this.onFilterTap,
    this.onChanged,
    this.readOnly = false,
    this.hasActiveFilter = false,
    this.showBorder = false,
  });

  @override
  State<MoboSearchBar> createState() => _MoboSearchBarState();
}

/// State for [MoboSearchBar]; debounces text changes before reporting them.
class _MoboSearchBarState extends State<MoboSearchBar> {
  // Matches the reference apps' design drop-shadow: X 3, Y 11, blur 8.5,
  // spread -3, black @ 4%.
  /// Soft drop shadow applied to the field and filter button in light mode.
  static final List<BoxShadow> _designShadow = [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.04),
      offset: const Offset(3, 11),
      blurRadius: 8.5,
      spreadRadius: -3,
    ),
  ];

  /// Height of the field and the side length of the filter button.
  static const double _height = 48;
  /// Corner radius of the field and the filter button.
  static const double _radius = 12;

  // How long to wait after the user stops typing before actually searching.
  // Firing a request on every keystroke (the old behaviour) meant several
  // requests could be in flight at once, and a stale one for an earlier,
  // broader query could resolve *after* a newer one (or after the field was
  // cleared) and silently overwrite it with outdated results. Waiting for
  // typing to pause collapses a whole word into a single request.
  /// Pause after the last keystroke before the search callback fires.
  static const Duration _debounce = Duration(milliseconds: 450);
  /// Pending debounce timer, cancelled on each new keystroke, submit, clear and dispose.
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_rebuild);
  }

  @override
  void didUpdateWidget(MoboSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_rebuild);
      widget.controller.addListener(_rebuild);
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    widget.controller.removeListener(_rebuild);
    super.dispose();
  }

  /// Rebuilds so the clear button follows the controller text.
  void _rebuild() => setState(() {});

  /// Schedules [MoboSearchBar.onChanged] after the debounce delay, replacing any pending call.
  void _onFieldChanged(String value) {
    // The controller listener above (`_rebuild`) already redraws the clear
    // button as soon as the text changes; only the actual search callback
    // needs to wait for typing to pause.
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounce, () => widget.onChanged?.call(value));
  }

  /// Clears the text and immediately reports an empty query.
  void _clear() {
    _debounceTimer?.cancel();
    widget.controller.clear();
    widget.onChanged?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasFilter = widget.onFilterTap != null;

    final surface   = isDark ? AppColors.elevatedDark : AppColors.surfaceLight;
    final textColor = isDark ? Colors.white : AppColors.textPrimary;
    final hintColor = isDark ? Colors.white.withValues(alpha: 0.55) : AppColors.textHint;
    final iconColor = isDark ? Colors.white.withValues(alpha: 0.70) : AppColors.textHint;

    return Row(
      children: [
        Expanded(
          child: _buildSearchField(isDark, surface, textColor, hintColor, iconColor),
        ),
        if (hasFilter) ...[
          const SizedBox(width: 10),
          _buildFilterButton(isDark, surface),
        ],
      ],
    );
  }

  /// Builds the rounded text field with the search icon and a clear button when non-empty.
  Widget _buildSearchField(
    bool isDark,
    Color surface,
    Color textColor,
    Color hintColor,
    Color iconColor,
  ) {
    return Container(
      height: _height,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(_radius),
        border: widget.showBorder
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : const Color(0xFFE5E7EB),
                width: 1,
              )
            : null,
        boxShadow: isDark ? [] : _designShadow,
      ),
      child: TextField(
        controller: widget.controller,
        readOnly: widget.readOnly,
        onChanged: widget.onChanged == null ? null : _onFieldChanged,
        textInputAction: TextInputAction.search,
        onSubmitted: widget.onChanged == null
            ? null
            : (value) {
                // Pressing the keyboard's search/done action means typing is
                // definitely complete — search right away instead of
                // waiting out the debounce.
                _debounceTimer?.cancel();
                widget.onChanged!(value);
              },
        style: TextStyle(fontSize: 14, color: textColor),
        decoration: InputDecoration(
          isCollapsed: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          hintText: widget.hintText,
          hintStyle:
              TextStyle(color: hintColor, fontWeight: FontWeight.w400, fontSize: 14),
          prefixIcon: Padding(
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: HugeIcon(
              icon: HugeIcons.strokeRoundedSearch01,
              size: 20,
              color: iconColor,
            ),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
          suffixIcon: widget.controller.text.isNotEmpty
              ? IconButton(
                  splashRadius: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    size: 18,
                    color: iconColor,
                  ),
                  onPressed: _clear,
                )
              : null,
          suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          filled: false,
        ),
      ),
    );
  }

  /// Builds the square filter button next to the field.
  Widget _buildFilterButton(bool isDark, Color surface) {
    // Same funnel icon, size and ink as the Mobo Events app's filter button.
    final iconColor = isDark ? Colors.white70 : const Color(0xFF5F5F5F);

    return Container(
      width: _height,
      height: _height,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(_radius),
        border: widget.showBorder
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : const Color(0xFFE5E7EB),
                width: 1,
              )
            : null,
        boxShadow: isDark ? [] : _designShadow,
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(_radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(_radius),
          onTap: widget.readOnly ? null : widget.onFilterTap,
          child: Center(
            child: Icon(
              Icons.filter_alt_outlined,
              size: 22,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }
}
