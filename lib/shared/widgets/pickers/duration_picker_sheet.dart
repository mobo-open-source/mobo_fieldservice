import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../core/const/app_colors.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Hard ceiling on typed hour entry — high enough that no realistic
/// timesheet entry will ever hit it, while still keeping the field
/// well-defined (unbounded text input has no natural upper bound to clamp to).
const int _kMaxHours = 999999;

/// Shared bottom-sheet duration picker with two entry modes:
/// - **Wheel**: scroll wheels for hours (0–50, or higher via Custom) and
///   minutes (0–59) — pure scrolling, no hidden tap gestures.
/// - **Custom**: two dedicated, labeled number fields for typing an exact
///   duration directly, switched to via an explicit segmented toggle.
/// Used everywhere in the app that logs/edits a duration in hours (Add
/// Timesheet, Edit Timesheet, task timesheet entries, etc.) so the
/// interaction is identical across screens.
/// Entry point for the shared duration picker bottom sheet; see [pickHours].
class DurationPickerSheet {
  DurationPickerSheet._();

  /// Opens the sheet and returns the picked duration in decimal hours
  /// (e.g. 1.5 for 1h30m), or null if the user cancelled.
  static Future<double?> pickHours(
    BuildContext context, {
    required double initialHours,
  }) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final totalMinutes =
        (initialHours * 60).round().clamp(0, _kMaxHours * 60 + 59);
    final picked = await _DurationPickerSheetWidget.show(
      context,
      initialHour: totalMinutes ~/ 60,
      initialMinute: totalMinutes % 60,
      isDark: isDark,
    );
    if (picked == null) return null;
    return picked.$1 + picked.$2 / 60.0;
  }
}

/// Bottom sheet content of [DurationPickerSheet]: the wheel / custom toggle,
/// the hour and minute inputs and the Cancel / OK buttons.
class _DurationPickerSheetWidget extends StatefulWidget {
  final int initialHour;
  final int initialMinute;
  final bool isDark;

  const _DurationPickerSheetWidget({
    required this.initialHour,
    required this.initialMinute,
    required this.isDark,
  });

  /// Shows the sheet as a modal bottom sheet and returns the chosen
  /// (hours, minutes) pair, or null if it was dismissed or cancelled.
  static Future<(int, int)?> show(
    BuildContext context, {
    required int initialHour,
    required int initialMinute,
    required bool isDark,
  }) {
    return showModalBottomSheet<(int, int)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _DurationPickerSheetWidget(
        initialHour: initialHour,
        initialMinute: initialMinute,
        isDark: isDark,
      ),
    );
  }

  @override
  State<_DurationPickerSheetWidget> createState() =>
      _DurationPickerSheetWidgetState();
}

/// State of the picker sheet; holds the selected hour and minute and the
/// controllers for both entry modes.
class _DurationPickerSheetWidgetState
    extends State<_DurationPickerSheetWidget> {
  static const _wheelHeight = 180.0;
  static const _itemExtent = 44.0;

  late int _hour = widget.initialHour;
  late int _minute = widget.initialMinute;
  late final FixedExtentScrollController _hourCtrl =
      FixedExtentScrollController(initialItem: widget.initialHour.clamp(0, 50));
  late final FixedExtentScrollController _minuteCtrl =
      FixedExtentScrollController(initialItem: widget.initialMinute.clamp(0, 59));

  bool _isCustomMode = false;

  // The hour wheel only has 51 items (0–50), so a typed value above 50 is
  // displayed at index 50 (see `isHours` branch in `_column`'s itemBuilder)
  // and the controller is force-jumped there just to keep it in range. That
  // jump itself fires `onSelectedItemChanged` with index 50, which — without
  // this guard — would blindly overwrite `_hour` back down to 50 and discard
  // whatever was actually typed (e.g. typing 75 would "snap" to 50).
  bool _suppressHourWheelSync = false;

  late final _hourTextCtrl = TextEditingController(
      text: widget.initialHour.toString().padLeft(2, '0'));
  late final _minuteTextCtrl = TextEditingController(
      text: widget.initialMinute.toString().padLeft(2, '0'));
  final _hourFocus = FocusNode();
  final _minuteFocus = FocusNode();

  /// Rebuilds when either custom field gains or loses focus so its border can
  /// highlight.
  @override
  void initState() {
    super.initState();
    _hourFocus.addListener(() => setState(() {}));
    _minuteFocus.addListener(() => setState(() {}));
  }

  /// Disposes the wheel and text controllers and focus nodes.
  @override
  void dispose() {
    _hourCtrl.dispose();
    _minuteCtrl.dispose();
    _hourTextCtrl.dispose();
    _minuteTextCtrl.dispose();
    _hourFocus.dispose();
    _minuteFocus.dispose();
    super.dispose();
  }

  /// Switches between Wheel and Custom ([custom] true) entry.
  ///
  /// Entering Custom seeds the text fields from the wheels; leaving it commits
  /// the typed values and moves the wheels to them.
  void _switchMode(bool custom) {
    if (_isCustomMode == custom) return;
    if (custom) {
      // Entering Custom: seed the text fields from the wheel's current value.
      _hourTextCtrl.text = _hour.toString().padLeft(2, '0');
      _minuteTextCtrl.text = _minute.toString().padLeft(2, '0');
    } else {
      // Leaving Custom: commit whatever was typed, then park the wheels there.
      final h = int.tryParse(_hourTextCtrl.text.trim());
      final m = int.tryParse(_minuteTextCtrl.text.trim());
      if (h != null) _hour = h.clamp(0, _kMaxHours);
      if (m != null) _minute = m.clamp(0, 59);
      final targetHourIndex = _hour.clamp(0, 50);
      if (_hourCtrl.hasClients && _hourCtrl.selectedItem != targetHourIndex) {
        _suppressHourWheelSync = true;
        _hourCtrl.jumpToItem(targetHourIndex);
      }
      if (_minuteCtrl.hasClients && _minuteCtrl.selectedItem != _minute) {
        _minuteCtrl.jumpToItem(_minute);
      }
    }
    setState(() => _isCustomMode = custom);
  }

  /// Parses the typed hour and minute fields into [_hour] and [_minute],
  /// clamping them to valid ranges and ignoring unparsable text.
  void _commitCustomFields() {
    final h = int.tryParse(_hourTextCtrl.text.trim());
    final m = int.tryParse(_minuteTextCtrl.text.trim());
    if (h != null) _hour = h.clamp(0, _kMaxHours);
    if (m != null) _minute = m.clamp(0, 59);
  }

  /// Decoration of the highlight box drawn behind the centre row of a wheel.
  BoxDecoration _selectionDecoration(bool isDark) => BoxDecoration(
        color: isDark ? AppColors.elevatedDark : AppColors.inputFillLight,
        borderRadius: BorderRadius.circular(10),
      );

  static const _toggleHeight = 44.0;
  static const _togglePad = 3.0;
  static const _toggleAnimDuration = Duration(milliseconds: 260);
  static const _toggleAnimCurve = Curves.easeOutCubic;

  /// Segmented "Wheel / Custom" toggle — the single, explicit entry point
  /// into typed duration entry, replacing the old hidden tap-on-number
  /// gesture. A single pill slides between the two segments (rather than
  /// each button independently popping its own background color), matching
  /// the feel of a standard iOS/Material segmented control.
  Widget _modeToggle(bool isDark) {
    return Container(
      height: _toggleHeight,
      padding: const EdgeInsets.all(_togglePad),
      decoration: BoxDecoration(
        color: isDark ? AppColors.elevatedDark : AppColors.inputFillLight,
        borderRadius: BorderRadius.circular(12),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segmentWidth = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedAlign(
                duration: _toggleAnimDuration,
                curve: _toggleAnimCurve,
                alignment:
                    _isCustomMode ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: segmentWidth,
                  decoration: BoxDecoration(
                    color: primaryColor,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: [
                      BoxShadow(
                        color: primaryColor.withValues(alpha: 0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: _modeToggleButton(
                      label: 'Wheel',
                      icon: Icons.rotate_right_rounded,
                      selected: !_isCustomMode,
                      isDark: isDark,
                      onTap: () => _switchMode(false),
                    ),
                  ),
                  Expanded(
                    child: _modeToggleButton(
                      label: 'Custom',
                      icon: Icons.edit_rounded,
                      selected: _isCustomMode,
                      isDark: isDark,
                      onTap: () => _switchMode(true),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Builds one segment of the Wheel / Custom toggle, fading its colours between
  /// selected and unselected.
  Widget _modeToggleButton({
    required String label,
    required IconData icon,
    required bool selected,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final unselectedColor = isDark ? Colors.white60 : Colors.black45;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox.expand(
        child: TweenAnimationBuilder<double>(
          // begin == end on the very first build so the initial render is
          // static (no flash-in); TweenAnimationBuilder bridges smoothly
          // from whatever the current value is whenever `end` later changes
          // (i.e. on an actual Wheel/Custom switch), which is where the
          // animation actually happens.
          tween: Tween(begin: selected ? 1.0 : 0.0, end: selected ? 1.0 : 0.0),
          duration: _toggleAnimDuration,
          curve: _toggleAnimCurve,
          builder: (context, t, child) {
            final color = Color.lerp(unselectedColor, Colors.white, t)!;
            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 16, color: color),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Builds one wheel column of [count] items.
  ///
  /// For the hour wheel ([isHours]) a [currentValue] above 50 (typed in Custom
  /// mode) is shown on the last wheel item, since the wheel stops at 50.
  Widget _column({
    required FixedExtentScrollController wheelCtrl,
    required int count,
    required int currentValue,
    required ValueChanged<int> onWheelChanged,
    bool isHours = false,
  }) {
    final isDark = widget.isDark;
    const centerTop = (_wheelHeight - _itemExtent) / 2;

    return SizedBox(
      width: 96,
      height: _wheelHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 1. Background selection highlight box (placed behind CupertinoPicker)
          Positioned(
            top: centerTop,
            left: 4,
            right: 4,
            height: _itemExtent,
            child: Container(
              decoration: _selectionDecoration(isDark),
            ),
          ),
          // 2. Wheel picker — scroll only, no tap-to-edit overlay.
          CupertinoPicker.builder(
            scrollController: wheelCtrl,
            itemExtent: _itemExtent,
            diameterRatio: 1.5,
            squeeze: 1.1,
            selectionOverlay: const SizedBox.shrink(),
            onSelectedItemChanged: onWheelChanged,
            childCount: count,
            itemBuilder: (ctx, i) {
              final String text;
              if (isHours && currentValue > 50 && i == 50) {
                text = currentValue.toString();
              } else {
                text = i.toString().padLeft(2, '0');
              }
              return Center(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// One labeled input in Custom mode — a full-size, always-visible text
  /// field (not overlaid on a wheel), so there's no ambiguity about where
  /// to tap to type a value.
  Widget _customField({
    required String label,
    required TextEditingController controller,
    required FocusNode focusNode,
    required int maxLength,
    required ValueChanged<String> onChanged,
  }) {
    final isDark = widget.isDark;
    final focused = focusNode.hasFocus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 56,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isDark ? AppColors.elevatedDark : AppColors.inputFillLight,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focused
                  ? primaryColor
                  : (isDark ? Colors.white12 : Colors.grey.shade200),
              width: focused ? 1.4 : 1,
            ),
          ),
          child: TextField(
            controller: controller,
            focusNode: focusNode,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            maxLength: maxLength,
            cursorColor: primaryColor,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : Colors.black87,
            ),
            decoration: const InputDecoration(
              counterText: '',
              isDense: true,
              isCollapsed: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }

  /// Builds the sheet: drag handle, title, mode toggle, the wheels or custom
  /// fields for the current mode, and the Cancel / OK buttons. OK pops the
  /// (hours, minutes) pair.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final sheetBg = isDark ? AppColors.cardDark : Colors.white;

    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.grey.shade200,
            width: 1,
          ),
        ),
        child: SafeArea(top: false, child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white24 : Colors.black12,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Select Duration',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded,
                        color: isDark ? Colors.white54 : Colors.black45),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: _modeToggle(isDark),
            ),
            if (!_isCustomMode) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('Hours',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white60 : Colors.black54)),
                    const SizedBox(width: 66),
                    Text('Minutes',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white60 : Colors.black54)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _column(
                      wheelCtrl: _hourCtrl,
                      count: 51,
                      currentValue: _hour,
                      onWheelChanged: (i) {
                        if (_suppressHourWheelSync) {
                          _suppressHourWheelSync = false;
                          return;
                        }
                        setState(() => _hour = i);
                      },
                      isHours: true,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(':',
                          style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : Colors.black87)),
                    ),
                    _column(
                      wheelCtrl: _minuteCtrl,
                      count: 60,
                      currentValue: _minute,
                      onWheelChanged: (i) => setState(() => _minute = i),
                    ),
                  ],
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _customField(
                        label: 'Hours',
                        controller: _hourTextCtrl,
                        focusNode: _hourFocus,
                        maxLength: 6,
                        onChanged: (v) {
                          final n = int.tryParse(v.trim());
                          if (n != null) _hour = n.clamp(0, _kMaxHours);
                        },
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _customField(
                        label: 'Minutes',
                        controller: _minuteTextCtrl,
                        focusNode: _minuteFocus,
                        maxLength: 2,
                        onChanged: (v) {
                          final n = int.tryParse(v.trim());
                          if (n != null) _minute = n.clamp(0, 59);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryColor,
                        side: const BorderSide(color: primaryColor, width: 1.4),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Text('Cancel',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: primaryColor,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                      onPressed: () {
                        if (_isCustomMode) _commitCustomFields();
                        Navigator.of(context).pop((_hour, _minute));
                      },
                      child: const Text('OK',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        )),
      ),
    );
  }
}
