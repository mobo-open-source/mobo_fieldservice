import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../pagination/pagination_controls.dart';

/// Standard filter-badge + pagination row used below every list screen's
/// search bar (timesheet, tasks, employees).
///
/// Matches mobo_crm reference exactly:
/// - Filter badge: solid black bg, borderRadius 20, padding 10×5,
///   count bold 12 white, "active" regular 12 white, gap 5
/// - GroupBy badge: black bg, borderRadius 12, padding 8×6,
///   HugeIcons.strokeRoundedLayer size 14 white, label 12 w500 white,
///   maxWidth 50 with ellipsis
/// - No filter text: fontSize 12.5, Colors.grey[700], w500
class FilterStatusRow extends StatelessWidget {
  final int filterCount;
  final String? groupByLabel;
  final bool isDark;
  final String paginationText;
  final bool canPrev;
  final bool canNext;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  /// Whether the record limit has actually been breached (more than one
  /// page) — the record-count pill always shows regardless; this only
  /// controls whether the prev/next arrows appear next to it.
  final bool hasMultiplePages;
  /// Whether there are any records at all. The count pill (and arrows) are
  /// only useful once there's something to count — with zero records
  /// there's nothing to show, so the whole pagination block is hidden.
  final bool hasRecords;

  const FilterStatusRow({
    super.key,
    required this.filterCount,
    this.groupByLabel,
    required this.isDark,
    required this.paginationText,
    required this.canPrev,
    required this.canNext,
    required this.onPrev,
    required this.onNext,
    required this.hasMultiplePages,
    required this.hasRecords,
  });

  @override
  Widget build(BuildContext context) {
    final hasFilter = filterCount > 0;
    final hasGroup =
        groupByLabel != null && groupByLabel!.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 16, bottom: 6),
      child: Row(
        children: [
          // ── Left: filter + groupBy badges ──────────────────────────────
          if (hasFilter || hasGroup)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (hasFilter) _ActiveFilterPill(isDark: isDark, count: filterCount),
                if (hasFilter && hasGroup) const SizedBox(width: 8),
                if (hasGroup) _GroupByPill(label: groupByLabel!),
              ],
            )
          else
            // ── No filter text ─────────────────────────────────────────
            Text(
              'No filters applied',
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.grey[700],
                fontWeight: FontWeight.w500,
              ),
            ),

          // ── Right: pagination ─────────────────────────────────────────
          if (hasRecords) ...[
            const Spacer(),
            PaginationControls(
              canGoToPreviousPage: canPrev,
              canGoToNextPage: canNext,
              onPreviousPage: onPrev,
              onNextPage: onNext,
              paginationText: paginationText,
              isDark: isDark,
              showArrows: hasMultiplePages,
            ),
          ],
        ],
      ),
    );
  }
}

/// Active filter count pill — solid black fill, white text, fully rounded.
///
/// Sizes: padding 10×5, borderRadius 20, count bold 12, label 12, gap 5.
/// Solid black + white text regardless of theme (matches the reference
/// design exactly — this pill doesn't invert for dark mode).
class _ActiveFilterPill extends StatelessWidget {
  final bool isDark;
  final int count;

  const _ActiveFilterPill({required this.isDark, required this.count});

  @override
  Widget build(BuildContext context) {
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

/// GroupBy indicator pill — solid black bg, layer icon + truncated label.
///
/// Sizes: padding 8×6, borderRadius 12, icon size 14, label 12 w500,
/// maxWidth 50 with ellipsis.
class _GroupByPill extends StatelessWidget {
  final String label;

  const _GroupByPill({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HugeIcon(
            icon: HugeIcons.strokeRoundedLayer,
            size: 14,
            color: Colors.white,
          ),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 50),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
