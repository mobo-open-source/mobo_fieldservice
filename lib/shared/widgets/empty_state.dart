import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../core/const/app_colors.dart';

/// Full-area empty-list placeholder: a Lottie illustration (icon fallback), a
/// title, an optional subtitle and an optional outlined action button.
///
/// The content is centred when there is room and scrolls when the area is
/// shorter than the content, so the action button is never clipped.
class EmptyState extends StatelessWidget {
  final String title;
  final String? subtitle;
  /// Asset path of the Lottie illustration, e.g. assets/lottie/empty_box.json.
  final String? lottieAsset;

  /// Icon shown only when the Lottie animation cannot be loaded; defaults to
  /// an inbox icon.
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  /// A search, filter or group-by is what emptied the list: shows the
  /// "No results found" wording (as the CRM) and a "Clear All Filters" button
  /// wired to [onAction], whatever [title] / [subtitle] / [actionLabel] say.
  final bool isFiltered;

  const EmptyState({
    super.key,
    required this.title,
    this.subtitle,
    this.lottieAsset,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.padding = const EdgeInsets.all(24),
    this.isFiltered = false,
  });

  /// Builds the illustration, texts and action, applying the "No results found"
  /// wording when [isFiltered] is set and shrinking the animation on short
  /// (landscape) screens.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final effectiveLottie = (lottieAsset != null && lottieAsset!.isNotEmpty)
        ? lottieAsset!
        : 'assets/lotties/empty ghost.json';

    // A phone in landscape is only ~300-400dp tall: shrink the animation.
    final short = MediaQuery.sizeOf(context).height < 500;
    final size = short ? 130.0 : 220.0;
    final shownTitle = isFiltered ? 'No results found' : title;
    final shownSubtitle =
        isFiltered ? 'Try adjusting your filters or group by' : subtitle;
    final shownActionLabel = isFiltered ? 'Clear All Filters' : actionLabel;

    final illustration = Lottie.asset(
      effectiveLottie,
      width: size,
      height: size,
      repeat: true,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stack) => Icon(
        icon ?? Icons.inbox_outlined,
        size: 80,
        color: isDark ? Colors.grey[600] : Colors.grey[400],
      ),
    );

    // Centre the content when there's room, and scroll (instead of clipping
    // the action button) when the area is shorter than the content.
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight
                ? (constraints.maxHeight - padding.vertical).clamp(
                    0.0,
                    double.infinity,
                  )
                : 0,
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                illustration,
                const SizedBox(height: 4),
                Text(
                  shownTitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                if (shownSubtitle != null && shownSubtitle.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    shownSubtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
                if (shownActionLabel != null && onAction != null) ...[
                  SizedBox(height: short ? 12 : 20),
                  _EmptyStateAction(label: shownActionLabel, onPressed: onAction),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// The action of an empty list: outlined in Mobo (border and text), 48px tall,
/// radius 12 — "Clear All Filters" when a filter emptied the list, "Retry"
/// otherwise.
class _EmptyStateAction extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const _EmptyStateAction({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.primary, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}
