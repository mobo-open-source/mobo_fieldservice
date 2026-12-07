import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../core/const/app_colors.dart';
import '../../model/task_filter.dart';
import '../../model/task_kanban.dart';
import '../../provider/task_provider.dart';
import 'task_kanban_card.dart';

/// The Task tab's Kanban board -- Odoo's default Field Service view.
///
/// Out of the box it is what the backend shows for "My Tasks": one column per
/// planned start day, earliest first, with unscheduled tasks in a leading
/// **None** column. Choosing a "Group by" re-cuts the same board by stage,
/// assignee, project, priority or deadline, so the board and the list always
/// agree on what a group is.
///
/// Laid out like mobo_crm's board: 304px rounded columns scrolling sideways,
/// each with a black "name + count" pill as its header. Here each column owns
/// its header above its own vertical list, so the header stays put while the
/// cards scroll, and nothing needs the CRM's header/board scroll-sync.
class TaskKanbanBoard extends StatelessWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  const TaskKanbanBoard({super.key, required this.isDark});

  /// Maximum width of a column; narrower screens shrink it to leave a peek of the next one.
  static const double _maxColumnWidth = 304;

  @override
  /// Builds the board from [TaskProvider]: date columns by default, or columns for the
  /// active group-by. Columns scroll sideways, pull-to-refresh reloads the tasks, and a
  /// note is shown under the board when the results were truncated.
  Widget build(BuildContext context) {
    final p = context.watch<TaskProvider>();
    final groupBy = p.groupBy;

    final columns = groupBy == TaskGroupBy.none
        ? buildDateColumns(p.tasks)
        : buildGroupColumns(
            groupBy,
            p.grouped,
            // Every spelling, so a "new" column sorts with "New".
            stageOrder: [
              for (final o in p.stageOptions)
                ...(o.names.isEmpty ? [o.name] : o.names),
            ],
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        // Never wider than the screen minus a peek of the next column, so a
        // narrow phone doesn't clip the card edges.
        final width = math.min(_maxColumnWidth, constraints.maxWidth - 40);
        return Column(
          children: [
            Expanded(
              child: RefreshIndicator(
                color: primaryColor,
                // The columns scroll vertically inside a sideways list, which
                // puts them one level below the default (depth 0) predicate.
                notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
                onRefresh: () => context.read<TaskProvider>().refresh(),
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  // Room above/below the columns for their shadow, which
                  // would otherwise be clipped at the list's edge.
                  clipBehavior: Clip.none,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: columns.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  // Top-aligned with a loose height, so a column is only as
                  // tall as its cards (as mobo_event's board) and scrolls
                  // inside itself once it reaches the board's height.
                  itemBuilder: (_, i) => Align(
                    alignment: Alignment.topCenter,
                    child: SizedBox(
                      width: width,
                      child: _KanbanColumn(
                      key: ValueKey(columns[i].key),
                      column: columns[i],
                      isDark: isDark,
                        showStage: groupBy != TaskGroupBy.stage,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (p.isBoardTruncated)
              _TruncatedNote(
                shown: p.tasks.length,
                total: p.totalCount,
                isDark: isDark,
              ),
          ],
        );
      },
    );
  }
}

/// One rounded column of the board: its header pill above a vertical list of task cards.
class _KanbanColumn extends StatelessWidget {
  /// Column data (label and tasks) to display.
  final KanbanColumn column;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Whether the cards show their stage badge (off when columns are already stages).
  final bool showStage;

  const _KanbanColumn({
    super.key,
    required this.column,
    required this.isDark,
    required this.showStage,
  });

  @override
  /// Builds the column with layered shadows outside and a clipped body inside.
  /// The card list is shrink-wrapped so the column is only as tall as its cards.
  Widget build(BuildContext context) {
    // As mobo_event's kanban column: no outline -- the column reads by its
    // rounded shape and two layered, low-opacity shadows (a tight one close
    // to the edge, a wider one further out) that blend into one soft glow.
    // The shadow lives on an unclipped outer Container, because a clip on
    // the same decoration would clip the shadow away.
    final fill = isDark ? Colors.grey[850]! : Colors.white;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.22)
                : Colors.black.withValues(alpha: 0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.16)
                : Colors.black.withValues(alpha: 0.04),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: ColoredBox(
          color: fill,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ColumnHeader(column: column, isDark: isDark),
              // Loose: as tall as the cards, up to what the board leaves.
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  // Always scrollable so a short column can still be pulled
                  // down to refresh the board.
                  physics: const AlwaysScrollableScrollPhysics(),
                  // A little room below the last card so the column's own
                  // rounded bottom edge reads clearly.
                  padding: const EdgeInsets.only(bottom: 10),
                  itemCount: column.tasks.length,
                  itemBuilder: (_, i) => Padding(
                    // Same inset as the header, so a card's edges line up
                    // with the pill above it.
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: TaskKanbanCard(
                      key: ValueKey(column.tasks[i].id),
                      task: column.tasks[i],
                      isDark: isDark,
                      showStage: showStage,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The column title: mobo_event's stage pill -- "Title (count)", black (white
/// in dark mode).
class _ColumnHeader extends StatelessWidget {
  /// Column whose label and task count are shown.
  final KanbanColumn column;
  /// Whether the dark theme colours are used.
  final bool isDark;

  const _ColumnHeader({required this.column, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final pillStyle = TextStyle(
      color: isDark ? Colors.black : Colors.white,
      fontSize: 13,
      fontWeight: FontWeight.w700,
    );

    return Container(
      // Fills the column (the header is laid out with loose width).
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isDark ? Colors.white : Colors.black,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                column.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: pillStyle,
              ),
            ),
            Text(' (${column.tasks.length})', maxLines: 1, style: pillStyle),
          ],
        ),
      ),
    );
  }
}

/// Shown under the board when the server holds more matching tasks than the
/// board loads in one go (see [TaskProvider.kanbanLimit]).
class _TruncatedNote extends StatelessWidget {
  /// Number of tasks currently loaded on the board.
  final int shown;
  /// Number of tasks matching the filters on the server.
  final int total;
  /// Whether the dark theme colours are used.
  final bool isDark;

  const _TruncatedNote({
    required this.shown,
    required this.total,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.info.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline, size: 18, color: AppColors.info),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Showing $shown of $total tasks. Use search or filters to '
              'narrow the board.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
