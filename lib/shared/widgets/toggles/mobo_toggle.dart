import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:flutter/material.dart';

/// Pill-shaped on/off switch in the brand colours with an animated thumb.
class MoboToggle extends StatelessWidget {
  /// Whether the switch is on.
  final bool value;
  /// Called with the new value on tap; the switch ignores taps when null.
  final ValueChanged<bool>? onChanged;

  const MoboToggle({
    super.key,
    required this.value,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Semantics(
      button: true,
      toggled: value,
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          width: 56,
          height: 30,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            color: value
                ? AppColors.primary
                : (isDark ? Colors.grey[900] : Colors.white),
            border: value
                ? null
                : Border.all(color: AppColors.primary, width: 1.5),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              width: 24,
              height: 24,
              margin: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: value ? Colors.white : AppColors.primary,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
