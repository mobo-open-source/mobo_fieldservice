import 'package:flutter/material.dart';
import '../../../../shared/widgets/cards/stat_tile.dart';
import '../../../../shared/widgets/loaders/shimmer_skeleton.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Skeleton placeholder shown while the employee detail screen loads.
///
/// Mirrors the layout of the hero card, contact card, donut chart and stat tiles
/// so the content does not jump when the real data arrives.
class EmployeeDetailShimmer extends StatelessWidget {
  const EmployeeDetailShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.cardDark : Colors.white;
    final border = isDark ? AppColors.elevatedDark : AppColors.dividerLight;
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
      blurRadius: 10,
      offset: const Offset(0, 3),
    );

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Hero card shimmer ──────────────────────────────────────
          _CardShell(
            cardBg: cardBg,
            border: border,
            shadow: shadow,
            child: Column(
              children: [
                // Avatar
                SkeletonBox(
                  height: 88,
                  width: 88,
                  borderRadius: BorderRadius.circular(88 * 0.22),
                ),
                const SizedBox(height: 14),
                // Name
                const SkeletonLine(width: 160, height: 18),
                const SizedBox(height: 10),
                // Job title badge
                SkeletonBox(
                  height: 26,
                  width: 100,
                  borderRadius: BorderRadius.circular(20),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 12),
                // Meta chips row
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const SkeletonLine(width: 90, height: 12),
                    const SizedBox(width: 20),
                    const SkeletonLine(width: 80, height: 12),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // ── Contact card shimmer ───────────────────────────────────
          _CardShell(
            cardBg: cardBg,
            border: border,
            shadow: shadow,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                _ContactRowShimmer(),
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 66,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : Colors.black.withValues(alpha: 0.06),
                ),
                _ContactRowShimmer(),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // ── Section title shimmer ──────────────────────────────────
          const SkeletonLine(width: 160, height: 16),
          const SizedBox(height: 12),

          // ── Donut chart card shimmer ───────────────────────────────
          _CardShell(
            cardBg: cardBg,
            border: border,
            shadow: shadow,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonLine(width: 120, height: 15),
                const SizedBox(height: 6),
                const SkeletonLine(width: 180, height: 11),
                const SizedBox(height: 20),
                Row(
                  children: [
                    // Donut placeholder
                    SkeletonBox(
                      height: 130,
                      width: 130,
                      borderRadius: BorderRadius.circular(65),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          _LegendShimmer(),
                          SizedBox(height: 14),
                          _LegendShimmer(),
                          SizedBox(height: 14),
                          _LegendShimmer(),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // ── Stats grid + hours tiles (same order and size as the real
          // screen: four task tiles, then the two hours tiles) ──────────
          StatGrid(
            children: List.generate(4, (_) => const StatTileSkeleton()),
          ),
          const SizedBox(height: 12),
          StatGrid(
            children: List.generate(2, (_) => const StatTileSkeleton()),
          ),
        ],
      ),
    );
  }
}


/// Rounded, bordered, shadowed card container used by the shimmer sections.
class _CardShell extends StatelessWidget {
  final Widget child;
  final Color cardBg;
  final Color border;
  final BoxShadow shadow;
  final EdgeInsetsGeometry padding;

  const _CardShell({
    required this.child,
    required this.cardBg,
    required this.border,
    required this.shadow,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
        boxShadow: [shadow],
      ),
      padding: padding,
      child: child,
    );
  }
}

/// Skeleton version of a contact row (icon box, label line, value line, copy icon).
class _ContactRowShimmer extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          SkeletonBox(
              height: 36, width: 36, borderRadius: BorderRadius.circular(10)),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(width: 40, height: 10),
                SizedBox(height: 5),
                SkeletonLine(width: 160, height: 13),
              ],
            ),
          ),
          const SkeletonLine(width: 14, height: 14),
        ],
      ),
    );
  }
}

/// Skeleton version of one donut-chart legend row.
class _LegendShimmer extends StatelessWidget {
  const _LegendShimmer();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SkeletonBox(
            height: 10, width: 10, borderRadius: BorderRadius.circular(5)),
        const SizedBox(width: 8),
        const Expanded(child: SkeletonLine(height: 12)),
        const SizedBox(width: 8),
        const SkeletonLine(width: 24, height: 12),
      ],
    );
  }
}
