import 'package:flutter/material.dart';
import '../../../shared/widgets/cards/stat_tile.dart';
import '../../../shared/widgets/loaders/shimmer_skeleton.dart';

/// Loading state of [TaskStatsGrid]: same title gap, grid and tile size.
class TaskStatsShimmer extends StatelessWidget {
  const TaskStatsShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // "Task Overview" title
        const SkeletonLine(width: 110, height: 16),
        const SizedBox(height: 12),
        StatGrid(
          children: List.generate(4, (_) => const StatTileSkeleton()),
        ),
      ],
    );
  }
}
