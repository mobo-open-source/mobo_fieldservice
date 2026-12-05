import 'package:flutter/material.dart';

/// A pill-shaped tab button used to switch sections on the task detail screen.
/// The selected tab is filled black with white text.
class TaskPillTab extends StatelessWidget {
  /// Text shown in the pill.
  final String label;
  /// Whether this tab is the currently selected one.
  final bool selected;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Called when the pill is tapped.
  final VoidCallback onTap;

  const TaskPillTab({
    super.key,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Colors.black : (isDark ? Colors.grey[800] : Colors.white),
          border: Border.all(
            color: selected ? Colors.black : (isDark ? Colors.grey[600]! : Colors.grey[300]!),
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: selected ? FontWeight.bold : FontWeight.w600,
            color: selected ? Colors.white : (isDark ? Colors.grey[400] : Colors.grey[700]),
          ),
        ),
      ),
    );
  }
}
