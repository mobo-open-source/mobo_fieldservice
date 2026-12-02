import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Loading skeleton for the timesheet list: eight shimmering card placeholders.
class TimesheetShimmerList extends StatelessWidget {
  final bool isDark;

  const TimesheetShimmerList({super.key, required this.isDark});

  /// Builds the placeholder list using theme-aware shimmer colours.
  @override
  Widget build(BuildContext context) {
    final base = isDark ? AppColors.elevatedDark : AppColors.dividerLight;
    final highlight =
        isDark ? AppColors.shimmerHighDark : const Color(0xFFF5F5F5);

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: 8,
      separatorBuilder: (ctx, i) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) => Shimmer.fromColors(
        baseColor: base,
        highlightColor: highlight,
        child: Container(
          height: 86,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }
}
