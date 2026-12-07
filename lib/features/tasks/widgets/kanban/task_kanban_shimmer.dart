import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../../../../core/const/app_colors.dart';

/// Loading skeleton for the Task board: three columns, each a header pill, a
/// progress bar and a few cards -- the same shapes as the real board so the
/// swap doesn't jump.
class TaskKanbanShimmer extends StatelessWidget {
  final bool isDark;
  const TaskKanbanShimmer({super.key, required this.isDark});

  /// Builds three horizontally laid-out shimmering column skeletons.
  @override
  Widget build(BuildContext context) {
    final base = isDark ? AppColors.elevatedDark : AppColors.dividerLight;
    final highlight = isDark
        ? AppColors.shimmerHighDark
        : const Color(0xFFF5F5F5);

    return Shimmer.fromColors(
      baseColor: base,
      highlightColor: highlight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        itemCount: 3,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        // Top-aligned and only as tall as its cards, as the real columns.
        itemBuilder: (_, col) => Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 304,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _bar(width: 110, height: 33, radius: 20),
                  const SizedBox(height: 16),
                  for (var i = 0; i < (col == 1 ? 2 : 3); i++) ...[
                    _card(),
                    const SizedBox(height: 10),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Builds one placeholder task card (title, two meta lines, badge and avatar).
  Widget _card() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _bar(width: 160, height: 14, radius: 6),
        const SizedBox(height: 8),
        _bar(width: 120, height: 11, radius: 6),
        const SizedBox(height: 10),
        _bar(width: 200, height: 11, radius: 6),
        const SizedBox(height: 12),
        Row(
          children: [
            _bar(width: 56, height: 18, radius: 18),
            const Spacer(),
            _bar(width: 22, height: 22, radius: 11),
          ],
        ),
      ],
    ),
  );

  /// Builds a plain rounded placeholder bar of the given size and corner [radius].
  Widget _bar({
    required double width,
    required double height,
    required double radius,
  }) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(radius),
    ),
  );
}
