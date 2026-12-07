import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../toggles/mobo_checkbox.dart';

/// A form-row field that pairs a label with a [MoboCheckbox].
///
/// Tapping anywhere in the row toggles the value, exactly matching
/// the warrantyField / boolean toggle pattern used in create/edit task screens.
///
/// [label]      required field label text.
/// [value]      current bool value.
/// [onChanged]  callback; pass null to make the field read-only/disabled.
/// [isRequired] appends a red * to the label when true.
/// [isDark]     dark-mode flag (inherit from build context if omitted).
class MoboBoolField extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool isRequired;
  final bool isDark;

  const MoboBoolField({
    super.key,
    required this.label,
    required this.value,
    required this.isDark,
    this.onChanged,
    this.isRequired = false,
  });

  /// Builds the tappable row with the label on the left and the checkbox on the
  /// right; the whole row toggles [value] unless [onChanged] is null, in which
  /// case the label is greyed out.
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: label,
                  style: GoogleFonts.manrope(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: onChanged == null
                        ? (isDark ? Colors.white38 : Colors.black38)
                        : (isDark ? Colors.white : Colors.black87),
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
              ),
            ),
            const SizedBox(width: 12),
            MoboCheckbox(
              value: value,
              onChanged: onChanged,
              size: 22,
              radius: 6,
            ),
          ],
        ),
      ),
    );
  }
}
