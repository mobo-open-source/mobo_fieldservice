import 'package:flutter/material.dart';

/// Active filter count badge matching mobo_crm reference exactly.
///
/// Sizes (from reference):
/// - Pill padding: horizontal 10, vertical 5 · borderRadius 20
/// - Fill: solid Colors.black, regardless of theme
/// - Count text: fontSize 12, FontWeight.bold, white
/// - "active" text: fontSize 12, white
/// - Gap between count and label: SizedBox(width: 5)
/// - No filters text: fontSize 12.5, Colors.grey[700], FontWeight.w500
class ActiveFiltersBadge extends StatelessWidget {
  final int count;
  final bool isDark;

  const ActiveFiltersBadge({
    super.key,
    required this.count,
    required this.isDark,
    // kept for API compat
    ThemeData? theme,
    bool hasGroupBy = false,
  });

  @override
  Widget build(BuildContext context) {
    if (count == 0) {
      return Text(
        'No filters applied',
        style: TextStyle(
          fontSize: 12.5,
          color: Colors.grey[700],
          fontWeight: FontWeight.w500,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            count.toString(),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 5),
          const Text(
            'active',
            style: TextStyle(
              fontSize: 12,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
