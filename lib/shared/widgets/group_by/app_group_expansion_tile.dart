import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Standardized group expansion tile matching the reference design layout.
/// Collapsible card for one group of a grouped list.
///
/// The header shows an icon, the group [label] and a pluralised "[count]
/// [itemLabel]" caption, plus an optional [extraTrailing] widget and an
/// expand/collapse chevron. Tapping it calls [onToggle]; the parent owns the
/// [isExpanded] state and the [children] shown when expanded. [icon] may be a
/// HugeIcon icon or a Material [IconData].
class AppGroupExpansionTile extends StatelessWidget {
  final String label;
  final int count;
  final String itemLabel;
  final bool isDark;
  final bool isExpanded;
  final VoidCallback onToggle;
  final dynamic icon; // HugeIcon icon or IconData
  final Widget? extraTrailing;
  final List<Widget> children;

  const AppGroupExpansionTile({
    super.key,
    required this.label,
    required this.count,
    this.itemLabel = 'item',
    required this.isDark,
    required this.isExpanded,
    required this.onToggle,
    this.icon = HugeIcons.strokeRoundedTask01,
    this.extraTrailing,
    required this.children,
  });

  /// Builds the card with its tappable header and an animated body that cross-fades
  /// between the [children] list and nothing.
  @override
  Widget build(BuildContext context) {
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.07)
        : Colors.black.withValues(alpha: 0.06);

    final displayItemLabel = count == 1
        ? itemLabel
        : (itemLabel.endsWith('y')
            ? '${itemLabel.substring(0, itemLabel.length - 1)}ies'
            : '${itemLabel}s');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              blurRadius: 16,
              spreadRadius: 2,
              offset: const Offset(0, 6),
              color: Colors.black.withValues(alpha: 0.08),
            ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Header ──────────────────────────────────────────────
          InkWell(
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: primaryColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: icon is IconData
                        ? Icon(
                            icon as IconData,
                            color: primaryColor,
                            size: 20,
                          )
                        : HugeIcon(
                            icon: icon,
                            color: primaryColor,
                            size: 20,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: isDark ? Colors.white : Colors.black,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$count $displayItemLabel',
                          style: TextStyle(
                            fontSize: 14,
                            color: isDark ? Colors.grey[400] : Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (extraTrailing != null) ...[
                    extraTrailing!,
                    const SizedBox(width: 8),
                  ],
                  Icon(
                    isExpanded ? Icons.expand_less : Icons.expand_more,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                  ),
                ],
              ),
            ),
          ),

          // ── Animated Expandable Body ────────────────────────────
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            crossFadeState: isExpanded
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            firstChild: Column(
              children: [
                Divider(height: 1, thickness: 1, color: dividerColor),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: children,
                  ),
                ),
              ],
            ),
            secondChild: const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}
