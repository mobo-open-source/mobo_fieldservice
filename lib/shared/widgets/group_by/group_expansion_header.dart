import 'package:flutter/material.dart';

/// Standard top header bar displayed above grouped list tiles.
/// Displays group count on the left and 'Expand All' / 'Collapse All' buttons on the right.
class GroupExpansionHeader extends StatelessWidget {
  final int groupCount;
  final bool allExpanded;
  final bool anyExpanded;
  final bool isDark;
  final VoidCallback onExpandAll;
  final VoidCallback onCollapseAll;

  const GroupExpansionHeader({
    super.key,
    required this.groupCount,
    required this.allExpanded,
    required this.anyExpanded,
    required this.isDark,
    required this.onExpandAll,
    required this.onCollapseAll,
  });

  /// Builds the row with the group count and the "Expand All" / "Collapse All"
  /// buttons.
  ///
  /// "Expand All" is hidden when everything is already expanded (or there are
  /// no groups); "Collapse All" only appears when at least one group is open.
  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? Colors.grey[400] : Colors.grey[600];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '$groupCount ${groupCount == 1 ? 'group' : 'groups'}',
            style: TextStyle(
              color: textColor,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          Row(
            children: [
              if (!allExpanded && groupCount > 0)
                TextButton.icon(
                  onPressed: onExpandAll,
                  icon: const Icon(Icons.expand_more, size: 18),
                  label: const Text('Expand All'),
                  style: TextButton.styleFrom(
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              if (anyExpanded) ...[
                if (!allExpanded && groupCount > 0) const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: onCollapseAll,
                  icon: const Icon(Icons.expand_less, size: 18),
                  label: const Text('Collapse All'),
                  style: TextButton.styleFrom(
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
