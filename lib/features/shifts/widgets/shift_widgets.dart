import 'package:flutter/material.dart';

import '../../../core/const/app_colors.dart';
import '../model/shift_model.dart';

/// Status badge (§10 formula) for a shift state.
class ShiftStatusBadge extends StatelessWidget {
  /// The shift state to render.
  final ShiftState state;
  const ShiftStatusBadge({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final color = state.color;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        state.label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}

/// The web form's status bar: Draft › Scheduled › In Progress › Completed,
/// with the current state filled. Read-only -- the state moves through the
/// Publish / Start / Complete actions, as in Odoo.
class ShiftStatusBar extends StatelessWidget {
  /// The current shift state, shown filled.
  final ShiftState state;
  /// Whether the dark theme is active.
  final bool isDark;
  const ShiftStatusBar({super.key, required this.state, required this.isDark});

  /// Builds one chevron-separated pill per [ShiftState]; the current state is
  /// filled with the brand colour and earlier states are slightly emphasised.
  @override
  Widget build(BuildContext context) {
    final current = state.index;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final s in ShiftState.values) ...[
            if (s.index > 0)
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: isDark ? Colors.white30 : Colors.black26,
              ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: s.index == current
                    ? AppColors.primary
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                s.label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: s.index == current
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: s.index == current
                      ? Colors.white
                      : s.index < current
                      ? (isDark ? Colors.white70 : Colors.black87)
                      : (isDark ? Colors.white38 : Colors.black38),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Read-only priority stars (Odoo's 3-star widget).
class ShiftPriorityStars extends StatelessWidget {
  /// Priority from 0 to 3; that many stars are filled.
  final int priority;
  /// Whether the dark theme is active.
  final bool isDark;
  /// Icon size of each star.
  final double size;
  /// Whether unfilled stars are drawn; when false only filled stars show.
  final bool showEmpty;
  const ShiftPriorityStars({
    super.key,
    required this.priority,
    required this.isDark,
    this.size = 18,
    this.showEmpty = true,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          if (showEmpty || i < priority)
            Icon(
              i < priority ? Icons.star_rounded : Icons.star_outline_rounded,
              size: size,
              color: i < priority
                  ? const Color(0xFFFFB800)
                  : (isDark ? Colors.white30 : Colors.black26),
            ),
      ],
    );
  }
}

/// Resource names as tag chips (§10); "Open Shift" when there are none,
/// like the web form's placeholder.
class ShiftResourceChips extends StatelessWidget {
  /// Resources assigned to the shift (people or materials).
  final List<ShiftResource> resources;
  /// Whether the dark theme is active.
  final bool isDark;
  const ShiftResourceChips({
    super.key,
    required this.resources,
    required this.isDark,
  });

  /// Renders an italic "Open Shift" placeholder when there are no resources,
  /// otherwise a wrapped list of chips with an icon that tells materials from
  /// people.
  @override
  Widget build(BuildContext context) {
    if (resources.isEmpty) {
      return Text(
        'Open Shift',
        style: TextStyle(
          fontSize: 14,
          fontStyle: FontStyle.italic,
          color: isDark ? Colors.white54 : Colors.black45,
        ),
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final r in resources)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: isDark
                  ? AppColors.primary.withValues(alpha: 0.22)
                  : AppColors.primaryTint,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.primaryBorder30),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  r.isMaterial
                      ? Icons.build_circle_outlined
                      : Icons.person_outline_rounded,
                  size: 14,
                  color: isDark ? Colors.white : AppColors.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  r.name,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
