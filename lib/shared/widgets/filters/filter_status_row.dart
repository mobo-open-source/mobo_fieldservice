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

  /// Optional view switcher (e.g. Kanban / List) shown ahead of the
  /// pagination. Unlike the pagination it stays even when there are no
  /// records, so the user can always change view. Screens without one (the
  /// timesheet and assignee lists) leave it null and are unchanged.
  final Widget? viewSelector;

  /// Creates the row. [filterCount] and [groupByLabel] drive the left badges; the
  /// remaining parameters are passed through to [PaginationControls].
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
    this.viewSelector,
  });

  /// Builds the row: filter and group-by badges (or "No filters applied") on the
  /// left, then the optional [viewSelector] and, when [hasRecords] is true, the
  /// pagination controls on the right.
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
          // Flexible + horizontal scroll so that, with a view selector
          // sharing the row on a narrow phone, the badges give way instead
          // of overflowing (mobo_crm does the same with its chips).
          // Expanded (not Spacer + Flexible, which would split the free
          // space 50/50 and clip the badges while room is left).
          if (hasFilter || hasGroup)
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasFilter)
                        _ActiveFilterPill(isDark: isDark, count: filterCount),
                      if (hasFilter && hasGroup) const SizedBox(width: 8),
                      if (hasGroup) _GroupByPill(label: groupByLabel!),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            // ── No filter text ─────────────────────────────────────────
            Text(
              'No filters applied',
              style: TextStyle(
                fontSize: 12.5,
                color: Colors.grey[700],
                fontWeight: FontWeight.w500,
              ),
            ),
            const Spacer(),
          ],

          // ── Right: view selector + pagination ─────────────────────────
          ?viewSelector,
          if (hasRecords)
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
      ),
    );
  }
}

/// Active filter count pill — solid black fill, white text, fully rounded.
///
/// Sizes: padding 10×5, borderRadius 20, count bold 12, label 12, gap 5.
/// Solid black + white text regardless of theme (matches the reference
/// design exactly — this pill doesn't invert for dark mode).
/// Black pill showing the number of active filters (theme-independent).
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
/// Black pill showing the current group-by label next to a layer icon.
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
