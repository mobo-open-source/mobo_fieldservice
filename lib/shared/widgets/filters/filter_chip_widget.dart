import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

class FilterChipWidget extends StatelessWidget {
  final String label;
  final bool isSelected;
  final ValueChanged<bool> onSelected;

  const FilterChipWidget({
    super.key,
    required this.label,
    required this.isSelected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.primaryColor;

    return FilterChip(
      selected: isSelected,
      onSelected: onSelected,

      ///  Text
      label: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: isSelected
              ? Colors.white
              : (isDark ? Colors.white70 : Colors.black87),
        ),
      ),

      ///Background
      backgroundColor:
      isDark ? AppColors.searchDark : const Color(0xFFFCE4EC),
      selectedColor: primaryColor,

      ///Tick
      showCheckmark: true,
      checkmarkColor: Colors.white,

      /// Grey border (always)
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: isDark ? Colors.grey.shade700 : Colors.grey.shade400,
          width: 1,
        ),
      ),

      /// Reduce height
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),

      elevation: 0,
      pressElevation: 0,
    );
  }
}
