import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Labeled tap-to-select field that delegates the selection UI to the caller.
///
/// The [onTap] callback should open a bottom sheet, dialog, or overlay.
/// When items are already selected they are shown as red chip pills inside
/// the field via [chips]; [onChipRemove] handles chip removal by index.
///
/// Features:
/// - Label with optional red [isRequired] star
/// - Grey-filled container matching mobo form field style
/// - Optional [prefixIcon] (HugeIcon) and trailing chevron
/// - Multi-select chips display
/// - Dark/light mode via [isDark]
class MoboSelectorField extends StatelessWidget {
  final String label;
  final bool isRequired;
  final String? displayValue;
  final String hintText;
  final VoidCallback onTap;
  final dynamic prefixIcon;
  final bool showChevron;
  final bool isDark;
  final List<String>? chips;
  final ValueChanged<int>? onChipRemove;

  const MoboSelectorField({
    super.key,
    required this.label,
    required this.onTap,
    required this.isDark,
    this.isRequired = false,
    this.displayValue,
    this.hintText = 'Select...',
    this.prefixIcon,
    this.showChevron = true,
    this.chips,
    this.onChipRemove,
  });

  /// Builds the label stacked above the tappable selector box.
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(),
        const SizedBox(height: 8),
        _buildSelector(),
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

  /// Builds the tappable box: optional prefix icon, then either the removable
  /// [chips] or [displayValue] (falling back to an italic [hintText]), and an
  /// optional chevron.
  Widget _buildSelector() {
    final hasChips = chips != null && chips!.isNotEmpty;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.inputFill(isDark),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (prefixIcon != null) ...[
              HugeIcon(
                icon: prefixIcon,
                color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                size: 20,
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: hasChips
                  ? Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: chips!.asMap().entries.map((entry) {
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.primary.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                entry.value,
                                style: GoogleFonts.manrope(
                                  color: AppColors.primary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (onChipRemove != null) ...[
                                const SizedBox(width: 6),
                                GestureDetector(
                                  onTap: () => onChipRemove!(entry.key),
                                  child: const HugeIcon(
                                    icon: HugeIcons.strokeRoundedCancel01,
                                    size: 14,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      }).toList(),
                    )
                  : Text(
                      displayValue ?? hintText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: displayValue == null
                            ? (isDark
                                ? Colors.grey[600]!
                                : Colors.grey[400]!)
                            : (isDark ? Colors.white : Colors.black),
                        fontStyle: displayValue == null
                            ? FontStyle.italic
                            : FontStyle.normal,
                      ),
                    ),
            ),
            if (showChevron) ...[
              const SizedBox(width: 8),
              HugeIcon(
                icon: HugeIcons.strokeRoundedArrowDown01,
                color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                size: 18,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
