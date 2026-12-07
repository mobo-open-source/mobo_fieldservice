import 'package:flutter/material.dart';

import '../../core/const/app_colors.dart';

/// The fixed footer that holds a form's Save / Create button.
///
/// Used as a Scaffold's `bottomNavigationBar` (or at the foot of a Column),
/// so the button stays pinned under the scrolling fields. A soft shadow marks
/// its top edge, and it pads clear of the system navigation area.
class PinnedActionBar extends StatelessWidget {
  /// The action content (typically a full-width button) shown inside the bar.
  final Widget child;

  const PinnedActionBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.surfaceDark : Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: child,
        ),
      ),
    );
  }
}
