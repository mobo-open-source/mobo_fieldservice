import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../loaders/shimmer_skeleton.dart';

/// Stat card used by the Dashboard's Task Overview and the Assignee detail
/// screen, in the Mobo Sales dashboard's "Business Overview" design: the
/// figure, a grey title and a short description on the left, a tinted icon
/// badge on the right, all centred vertically; no border, and a soft shadow
/// tinted with the card's [color].
///
/// Lay tiles out with [StatGrid] so every one comes out the same size.
class StatTile extends StatelessWidget {
  /// The figure: build it with [valueStyle] (a `Text` or `AnimatedCount`).
  final Widget value;
  /// Short title shown under the figure.
  final String label;
  /// Secondary line of explanatory text (up to two lines).
  final String description;
  /// Icon data for the badge on the right.
  final List<List<dynamic>> icon;

  /// Accent: icon, badge tint and shadow tint.
  final Color color;
  /// Called when the tile is tapped; the tile is not tappable when null.
  final VoidCallback? onTap;

  const StatTile({
    super.key,
    required this.value,
    required this.label,
    required this.description,
    required this.icon,
    required this.color,
    this.onTap,
  });

  /// Inner padding of the tile.
  static const double _padding = 14;
  /// Corner radius of the tile.
  static const double _radius = 12;
  /// Vertical gap between the figure, title and description.
  static const double _gap = 4;

  // Line heights are explicit so [_minHeight] can add the text up exactly.
  /// Font size of the figure.
  static const double _valueSize = 22;
  /// Line-height multiplier of the figure.
  static const double _valueLine = 1.3;
  /// Font size of the title.
  static const double _labelSize = 15;
  /// Line-height multiplier of the title.
  static const double _labelLine = 1.3;
  /// Font size of the description.
  static const double _descSize = 11;
  /// Line-height multiplier of the description.
  static const double _descLine = 1.35;

  /// Height of the figure line for the given text scaler [s].
  static double _valueBox(TextScaler s) => s.scale(_valueSize) * _valueLine;

  /// Height the tallest content (two-line title and description) needs at
  /// the current text size — the grid never makes a tile shorter than this.
  static double _minHeight(BuildContext context) {
    final s = MediaQuery.textScalerOf(context);
    return _padding * 2 +
        _valueBox(s) +
        _gap +
        s.scale(_labelSize) * _labelLine * 2 +
        _gap +
        s.scale(_descSize) * _descLine * 2 +
        2; // rounding slack
  }

  /// Style for the [value] figure.
  static TextStyle valueStyle(bool isDark) => TextStyle(
    fontSize: _valueSize,
    fontWeight: FontWeight.w700,
    height: _valueLine,
    color: isDark ? Colors.white : Colors.black87,
  );

  /// Builds the card with the figure, title and description on the left and the
  /// tinted icon badge on the right.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final s = MediaQuery.textScalerOf(context);

    return _StatTileShell(
      onTap: onTap,
      shadowColor: isDark
          ? Colors.black.withValues(alpha: 0.15)
          : color.withValues(alpha: 0.08),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: _valueBox(s),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: value,
                  ),
                ),
                const SizedBox(height: _gap),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _labelSize,
                    fontWeight: FontWeight.w600,
                    height: _labelLine,
                    color: isDark ? Colors.grey[300] : Colors.grey[700],
                  ),
                ),
                const SizedBox(height: _gap),
                Text(
                  description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: _descSize,
                    height: _descLine,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: isDark ? 0.6 : 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: HugeIcon(
              icon: icon,
              size: 20,
              color: isDark ? Colors.white : color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Two columns of [StatTile]s (or [StatTileSkeleton]s), 16px apart, every
/// tile the same size: the Sales dashboard's 1.15 width-to-height, or taller
/// when a large system font size needs the room.
class StatGrid extends StatelessWidget {
  /// The tiles (or skeletons) to lay out, two per row.
  final List<Widget> children;
  const StatGrid({super.key, required this.children});

  /// Gap between tiles, both horizontally and vertically.
  static const double spacing = 16;
  /// Preferred width-to-height ratio of a tile.
  static const double _aspectRatio = 1.15;

  /// Builds a non-scrolling two-column grid whose tiles share one height: the
  /// ratio-based height, or taller when [StatTile._minHeight] needs it.
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final tileWidth = (c.maxWidth - spacing) / 2;
        final extent = math.max(
          tileWidth / _aspectRatio,
          StatTile._minHeight(context),
        );
        return GridView(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
            mainAxisExtent: extent,
          ),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: children,
        );
      },
    );
  }
}

/// Loading placeholder with the exact shell and layout of a [StatTile].
class StatTileSkeleton extends StatelessWidget {
  /// Creates the skeleton tile.
  const StatTileSkeleton({super.key});

  /// Builds the shell containing shimmering placeholder lines and icon box.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _StatTileShell(
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.15 : 0.04),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(width: 44, height: 22),
                SizedBox(height: 8),
                SkeletonLine(width: 90, height: 14),
                SizedBox(height: 8),
                SkeletonLine(width: 110, height: 10),
                SizedBox(height: 4),
                SkeletonLine(width: 80, height: 10),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SkeletonBox(
            height: 36,
            width: 36,
            borderRadius: BorderRadius.circular(10),
          ),
        ],
      ),
    );
  }
}

/// White / dark card, 12px radius, no border, soft shadow, 14px padding. The
/// shadow sits on an unclipped outer box; the Material inside clips the tap
/// ripple to the rounded shape.
class _StatTileShell extends StatelessWidget {
  /// Content of the card.
  final Widget child;
  /// Colour of the soft shadow.
  final Color shadowColor;
  /// Called when the card is tapped; the card is not tappable when null.
  final VoidCallback? onTap;

  const _StatTileShell({
    required this.child,
    required this.shadowColor,
    this.onTap,
  });

  /// Builds the shadowed card whose inner [Material] clips the tap ripple to the
  /// rounded shape.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(StatTile._radius);
    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: shadowColor,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: isDark ? Colors.grey[850] : Colors.white,
        clipBehavior: Clip.antiAlias,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(StatTile._padding),
            child: child,
          ),
        ),
      ),
    );
  }
}
