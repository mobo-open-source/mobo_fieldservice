import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Settings row with an icon, title and subtitle whose trailing control is a
/// dropdown of Odoo-provided options.
///
/// Can alternatively show a loader while options load, or the current value as
/// plain text when [readOnly]. Options are maps; [displayKey] and [valueKey]
/// select which entries give the label and the value.
class OdooDropdownTile extends StatelessWidget {
  /// Primary label (single line, ellipsized).
  final String title;
  /// Explanatory text under the title.
  final String subtitle;
  /// Leading HugeIcons icon data.
  final List<List<dynamic>> icon;
  /// Value of the currently selected option, or null when nothing is selected.
  final String? selectedValue;
  /// Available options as maps containing at least [valueKey] and [displayKey].
  final List<Map<String, dynamic>> options;
  /// Whether options are still being fetched; a loader replaces the dropdown while
  /// [options] is empty.
  final bool isLoading;

  /// Called with the newly picked value. Not needed (and never called) when
  /// [readOnly].
  final Function(String?)? onChanged;
  /// Key in each option map whose value is shown as the label.
  final String displayKey;
  /// Key in each option map whose value identifies the option.
  final String valueKey;
  /// When the options were last refreshed; shown as a relative "Last updated" line
  /// when non-null.
  final DateTime? lastUpdated;

  /// Shows the current value as plain text -- no dropdown arrow, nothing to
  /// tap -- for settings that are managed in Odoo and only viewed here.
  final bool readOnly;

  const OdooDropdownTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selectedValue,
    required this.options,
    required this.isLoading,
    this.onChanged,
    required this.displayKey,
    required this.valueKey,
    this.lastUpdated,
    this.readOnly = false,
  }) : assert(
         readOnly || onChanged != null,
         'An editable OdooDropdownTile needs onChanged',
       );

  /// Formats [dt] as a relative time ("Just now", "N min ago", "N hr ago") and
  /// as `yyyy-MM-dd` after a day; returns an empty string for null.
  String _formatLastUpdated(DateTime? dt) {
    if (dt == null) return '';
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} hr ago';
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }

  /// The label of the current value: its option's [displayKey] text, or the
  /// raw value when it isn't (or isn't yet) in [options].
  String get _currentLabel {
    for (final option in options) {
      if (option[valueKey] == selectedValue) {
        return (option[displayKey] ?? option[valueKey] ?? '').toString();
      }
    }
    return selectedValue ?? '';
  }

  /// Builds the tile, choosing between loader, read-only text and the dropdown.
  ///
  /// If [selectedValue] is not in [options] it is prepended as an extra entry so
  /// the dropdown can still display it.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Ensure the currently selected value exists in the options list
    final bool hasCurrent = options.any(
      (option) => option[valueKey] == selectedValue,
    );
    final List<Map<String, dynamic>> effectiveOptions = hasCurrent
        ? options
        : [
            {valueKey: selectedValue, displayKey: selectedValue},
            ...options,
          ];

    return ListTile(
      leading: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: HugeIcon(
            icon: icon,
            color: isDark ? Colors.grey[400]! : Colors.black,
            size: 20,
          ),
        ),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white : Colors.black87,
        ),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
            ),
          ),
          if (lastUpdated != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Last updated • ${_formatLastUpdated(lastUpdated)}',
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.grey[500] : Colors.grey[500],
                ),
              ),
            ),
        ],
      ),
      trailing: (isLoading && options.isEmpty)
          ? const SizedBox(
              width: 140,
              height: 32,
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: MoboLoader(),
                ),
              ),
            )
          : readOnly
          ? ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * .4,
              ),
              child: Text(
                _currentLabel,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            )
          : SizedBox(
              width: MediaQuery.of(context).size.width * .35,
              child: DropdownButton<String>(
                isExpanded: true,
                value:
                    effectiveOptions.any(
                      (option) => option[valueKey] == selectedValue,
                    )
                    ? selectedValue
                    : null,
                onChanged: onChanged,
                underline: const SizedBox(),
                selectedItemBuilder: (context) {
                  return effectiveOptions.map((option) {
                    final String displayText =
                        (option[displayKey] ?? option[valueKey] ?? '')
                            .toString();
                    return Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        displayText,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    );
                  }).toList();
                },
                items: effectiveOptions.map((Map<String, dynamic> option) {
                  final String displayText =
                      (option[displayKey] ?? option[valueKey] ?? '').toString();

                  return DropdownMenuItem<String>(
                    value: option[valueKey],
                    child: Text(
                      displayText,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    );
  }
}
