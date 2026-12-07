import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Reusable pagination controls matching mobo_crm reference exactly.
///
/// Sizes (from reference):
/// - Pill: padding horizontal 10, vertical 5 · borderRadius 20 · fontSize 13
/// - Icons: HugeIcons strokeRoundedArrowLeft/Right01 · size 20
/// - Icon tap padding: vertical 8, horizontal 4
/// - Active icon color: isDark → white, light → grey[700]
/// - Disabled icon color: grey[400]
class PaginationControls extends StatelessWidget {
  final bool canGoToPreviousPage;
  final bool canGoToNextPage;
  final VoidCallback onPreviousPage;
  final VoidCallback onNextPage;
  final String paginationText;
  final bool isDark;
  /// The record-count pill always shows; the prev/next arrows only make
  /// sense once there's more than one page, so callers hide them here
  /// (rather than hiding the whole control) once the record limit is
  /// actually breached.
  final bool showArrows;

  const PaginationControls({
    super.key,
    required this.canGoToPreviousPage,
    required this.canGoToNextPage,
    required this.onPreviousPage,
    required this.onNextPage,
    required this.paginationText,
    required this.isDark,
    this.showArrows = true,
    // theme param kept for API compat but unused — derived from isDark
    ThemeData? theme,
  });

  /// Builds the record-count pill followed, when [showArrows] is true, by the
  /// previous/next arrows. An arrow whose direction is unavailable is greyed
  /// out and ignores taps.
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Record count pill ──────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[800] : Colors.grey[100],
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark ? Colors.grey[600]! : Colors.grey[300]!,
              width: 1,
            ),
          ),
          child: Text(
            paginationText,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ),

        if (showArrows) ...[
          // ── Prev arrow ──────────────────────────────────────────────────
          InkWell(
            onTap: canGoToPreviousPage ? onPreviousPage : null,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedArrowLeft01,
                size: 20,
                color: canGoToPreviousPage
                    ? (isDark ? Colors.white : Colors.grey[700]!)
                    : Colors.grey[400]!,
              ),
            ),
          ),

          // ── Next arrow ──────────────────────────────────────────────────
          InkWell(
            onTap: canGoToNextPage ? onNextPage : null,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(vertical: 8.0, horizontal: 4.0),
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedArrowRight01,
                size: 20,
                color: canGoToNextPage
                    ? (isDark ? Colors.white : Colors.grey[700]!)
                    : Colors.grey[400]!,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
