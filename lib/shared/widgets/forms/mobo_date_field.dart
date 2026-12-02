import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/core/widgets/mobo_date_picker.dart';

/// Labeled date-picker field that taps to open [MoboDatePicker].
///
/// Features:
/// - Label with optional red [isRequired] star
/// - Grey-filled container matching other mobo form fields
/// - Calendar icon prefix, formatted display ('MMM dd, yyyy')
/// - Optional clear (×) button via [clearable]
/// - Dark/light mode via [isDark]
class MoboDateField extends StatelessWidget {
  final String label;
  final bool isRequired;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final String hintText;
  final bool isDark;
  final bool clearable;

  const MoboDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.isDark,
    this.isRequired = false,
    this.hintText = 'Select date',
    this.clearable = false,
  });

  /// Opens the [MoboDatePicker] starting at the current value (or today) and
  /// reports the chosen date through [onChanged]. A dismissed picker changes
  /// nothing.
  Future<void> _pick(BuildContext context) async {
    final picked = await MoboDatePicker.show(
      context: context,
      initialDate: value ?? DateTime.now(),
    );
    if (picked != null) onChanged(picked);
  }

  /// Builds the label stacked above the tappable date box.
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(),
        const SizedBox(height: 8),
        _buildDateBox(context),
      ],
    );
  }

  /// Builds the field label, followed by a red asterisk when [isRequired].
  Widget _buildLabel() {
    return Text.rich(
      TextSpan(
        text: label,
        style: GoogleFonts.manrope(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white70 : const Color(0xFF7F7F7F),
        ),
        children: isRequired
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

  /// Builds the 50px tappable box showing the formatted date or [hintText],
  /// with a clear icon (when [clearable] and a value is set) or a dropdown
  /// arrow on the right.
  Widget _buildDateBox(BuildContext context) {
    final hasValue = value != null;
    return InkWell(
      onTap: () => _pick(context),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: AppColors.inputFill(isDark),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedCalendar03,
              size: 20,
              color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                hasValue
                    ? DateFormat('MMM dd, yyyy').format(value!)
                    : hintText,
                style: GoogleFonts.manrope(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: hasValue
                      ? (isDark ? Colors.white : Colors.black)
                      : (isDark ? Colors.grey[600]! : Colors.grey[400]!),
                  fontStyle:
                      hasValue ? FontStyle.normal : FontStyle.italic,
                ),
              ),
            ),
            if (clearable && hasValue)
              GestureDetector(
                onTap: () => onChanged(null),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedCancel01,
                  size: 18,
                  color: isDark ? Colors.grey[500]! : Colors.grey[400]!,
                ),
              )
            else
              HugeIcon(
                icon: HugeIcons.strokeRoundedArrowDown01,
                size: 18,
                color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
              ),
          ],
        ),
      ),
    );
  }
}
