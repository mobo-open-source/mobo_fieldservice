import 'package:flutter/material.dart';

import '../../../core/const/app_colors.dart';
import '../model/task_view_mode.dart';

/// The Kanban / List switcher shown in the Task tab's status row.
///
/// Same control as mobo_crm's view selector (`buildViewSelector`): a 35px
/// high, radius-10 control holding the current view's icon + label + a
/// chevron, opening a short menu of the available views. It shrinks its
/// text on narrow phones the way the CRM's does.
class TaskViewSelector extends StatelessWidget {
  final TaskViewMode mode;
  final ValueChanged<TaskViewMode> onChanged;
  final bool isDark;

  const TaskViewSelector({
    super.key,
    required this.mode,
    required this.onChanged,
    required this.isDark,
  });

  /// Builds the popup button showing the current view; selecting a different view
  /// calls [onChanged].
  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isSmall = screenWidth < 400;
    // On a very narrow phone the status row also holds the filter badges,
    // the count pill and the page arrows; the icon alone says "view" well
    // enough there and keeps everything on one line.
    final compact = screenWidth < 360;
    // As mobo_event's ViewModeSelector: every item the same plain text colour.
    final ink = isDark ? Colors.white : Colors.black87;

    // The gap to the next control sits outside the menu button, so the menu
    // lines up with the visible button's edges rather than an extra 6px.
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: PopupMenuButton<TaskViewMode>(
        tooltip: 'Switch view',
        position: PopupMenuPosition.under,
        // A compact menu dropped 6px below the button, left edges aligned,
        // about as wide as the button itself.
        offset: const Offset(0, 6),
        constraints: const BoxConstraints(minWidth: 110, maxWidth: 160),
        menuPadding: const EdgeInsets.symmetric(vertical: 4),
        padding: EdgeInsets.zero,
        // Marks the current view with the menu's own grey selected-row
        // highlight (and bold below), not a colour change.
        initialValue: mode,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        // Plain white (dark: the app's popup grey), per the Mobo popup spec.
        // The app theme sets no popup colour, so Material 3 would otherwise
        // paint the menu with a surface tinted from the pink brand colour.
        color: isDark ? AppColors.popupDark : Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        onSelected: (m) {
          if (m != mode) onChanged(m);
        },
        itemBuilder: (_) => [
          for (final m in TaskViewMode.values)
            PopupMenuItem<TaskViewMode>(
              value: m,
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(m.icon, size: 18, color: ink),
                  const SizedBox(width: 10),
                  Text(
                    m.label,
                    style: TextStyle(
                      color: ink,
                      fontSize: 13,
                      fontWeight: m == mode ? FontWeight.w700 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Container(
          constraints: BoxConstraints(
            minHeight: 36,
            maxWidth: screenWidth * (isSmall ? 0.28 : 0.32),
          ),
          padding: EdgeInsets.symmetric(horizontal: isSmall ? 8 : 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[850] : Colors.grey[100],
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(mode.icon, size: 18, color: ink),
              if (!compact) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    mode.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isSmall ? 11 : 13,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 4),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
