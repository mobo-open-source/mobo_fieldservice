import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../../../core/const/app_colors.dart';
import '../../../../shared/widgets/avatars/initials_avatar.dart';
import '../../../../shared/widgets/avatars/profile_avatar.dart';
import '../../../../shared/widgets/badges/corner_timer_badge.dart';
import '../../../../shared/widgets/badges/task_status_colors.dart';
import '../../../dashboard/provider/timesheet_provider.dart';
import '../../model/task_kanban.dart';
import '../../model/task_model.dart';
import '../../pages/task_detail_screen.dart';
import '../../provider/task_provider.dart';

/// A task card inside a kanban column.
///
/// Carries what Odoo's own Field Service kanban card does: the title with its
/// priority stars, "customer • city", the tags, the planned window, the
/// allocated hours, who it's assigned to, and a tick once it's done. Styled
/// per the Mobo kanban spec: a border instead of a shadow, so cards don't
/// compete with the column behind them.
class TaskKanbanCard extends StatelessWidget {
  /// Task shown on the card.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;

  /// Show the stage badge. Off when the board is already grouped by stage
  /// (the column header says it), on for the date columns.
  final bool showStage;

  const TaskKanbanCard({
    super.key,
    required this.task,
    required this.isDark,
    this.showStage = true,
  });

  /// Date format used for the planned start and end of a task.
  static final DateFormat _when = DateFormat('MMM d, h:mm a');

  /// "Nov 20, 4:00 PM → Nov 30, 5:00 PM", from whichever ends exist.
  static String scheduleText(TaskModel t) {
    final start = t.plannedDateBegin;
    final end = t.plannedDateEnd;
    return [
      if (start != null) _when.format(start),
      if (end != null) _when.format(end),
    ].join('  →  ');
  }

  /// "Azure Interior • Fremont".
  static String partnerLine(TaskModel t) => [
    t.partnerName,
    t.partnerCity,
  ].where((s) => s.trim().isNotEmpty).join(' • ');

  /// Opens the task detail screen and applies its result to [TaskProvider].
  /// An edited [TaskModel] is patched in place; `true` triggers a full refresh.
  Future<void> _open(BuildContext context) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => TaskDetailScreen(task: task)),
    );
    if (!context.mounted) return;
    // Same hand-back as the list card: an edited task is patched in place,
    // `true` means "something changed, reload".
    if (result is TaskModel) {
      context.read<TaskProvider>().updateTaskInMemory(result);
    } else if (result == true) {
      context.read<TaskProvider>().refresh();
    }
  }

  @override
  /// Builds the bordered card, greyed out when the task is done.
  /// Only the timer-running flag is selected from [TimesheetProvider], so a card
  /// rebuilds just when its own timer starts or stops.
  Widget build(BuildContext context) {
    final done = isTaskDone(task);
    return Opacity(
      // Odoo greys a finished card out; so do we.
      opacity: done ? 0.65 : 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(context),
        // Only this boolean, not the once-a-second elapsed time the ribbon
        // itself ticks on, so just this card rebuilds when its timer
        // starts or stops.
        child: Selector<TimesheetProvider, bool>(
          selector: (_, p) => p.isRunningOn(task.id),
          builder: (context, timerRunning, _) => Container(
            clipBehavior: Clip.hardEdge,
            decoration: BoxDecoration(
              color: isDark ? Colors.grey[850] : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.grey[700]! : Colors.grey[200]!,
                width: 1,
              ),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: _body(context, done, timerRunning),
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: CornerTimerBadge(taskId: task.id, cardRadius: 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the card content: name and stage badge, customer line, tags, schedule,
  /// and the priority/hours/assignees/done footer.
  /// When [timerRunning] the footer leaves room for the corner timer badge.
  Widget _body(BuildContext context, bool done, bool timerRunning) {
    // As mobo_event's kanban card: the name and the date in bold primary
    // text, the secondary line in grey.
    final strong = isDark ? Colors.white : AppColors.textPrimary;
    final muted = isDark ? Colors.grey[400]! : Colors.grey[600]!;
    final customer = partnerLine(task);
    final tags = kanbanTagsOf(task);
    final schedule = scheduleText(task);
    final people = kanbanAssigneesOf(task);
    // The stage, unless the column already says it -- but a done or
    // cancelled task always says so: in Odoo it keeps its stage column.
    final badge = task.isDone || task.isCancelled || showStage
        ? task.statusLabel
        : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Name + status badge on one line.
        Row(
          children: [
            Expanded(
              child: Text(
                task.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: strong,
                ),
              ),
            ),
            if (badge.isNotEmpty) ...[
              const SizedBox(width: 6),
              _StageBadge(stage: badge),
            ],
          ],
        ),
        if (customer.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            customer,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12.5, color: muted),
          ),
        ],
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in tags.take(3)) _TagChip(label: t, isDark: isDark),
              if (tags.length > 3)
                _TagChip(label: '+${tags.length - 3}', isDark: isDark),
            ],
          ),
        ],
        if (schedule.isNotEmpty) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: HugeIcon(
                  icon: HugeIcons.strokeRoundedCalendar03,
                  size: 14,
                  color: muted,
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  schedule,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: strong,
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        // Leaves room on the right for the corner timer ribbon while it shows.
        Padding(
          padding: EdgeInsets.only(right: timerRunning ? 74 : 0),
          child: Row(
            children: [
              if (task.priority > 0)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(
                    task.priority,
                    (_) => const Icon(
                      Icons.star_rounded,
                      size: 16,
                      color: Color(0xFFFFB800),
                    ),
                  ),
                ),
              if (task.allocatedHours > 0) ...[
                if (task.priority > 0) const SizedBox(width: 8),
                Icon(Icons.timer_outlined, size: 14, color: muted),
                const SizedBox(width: 3),
                Text(
                  task.allocatedHours.toStringAsFixed(2),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: muted,
                  ),
                ),
              ],
              const Spacer(),
              if (people.isNotEmpty) _Assignees(people: people),
              const SizedBox(width: 8),
              _DoneMark(done: done, isDark: isDark),
            ],
          ),
        ),
      ],
    );
  }
}

/// Tag chip -- the Mobo categorisation chip, a notch smaller for a card.
class _TagChip extends StatelessWidget {
  /// Tag text.
  final String label;
  /// Whether the dark theme colours are used.
  final bool isDark;
  const _TagChip({required this.label, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.primary.withValues(alpha: 0.18)
            : AppColors.primaryTint,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primaryBorder30, width: 1),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white : AppColors.primary,
        ),
      ),
    );
  }
}

/// Status badge (§10): the stage colour at 12%, no border.
class _StageBadge extends StatelessWidget {
  /// Stage name; its colour is resolved by [TaskStatusColors.forStage].
  final String stage;
  const _StageBadge({required this.stage});

  @override
  Widget build(BuildContext context) {
    final color = TaskStatusColors.forStage(stage);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        stage,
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

/// Up to three overlapping avatars -- profile photos, or initials where there
/// is no photo -- then a "+N".
class _Assignees extends StatelessWidget {
  /// Assignees to show; the first three are drawn and the rest collapse into "+N".
  final List<KanbanAssignee> people;
  const _Assignees({required this.people});

  @override
  Widget build(BuildContext context) {
    const size = 22.0;
    // Overlap just enough to read as a stack without covering the face (or
    // initials) of the avatar underneath.
    const step = 18.0;
    final shown = people.take(3).toList();
    final extra = people.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    final border = Theme.of(context).brightness == Brightness.dark
        ? AppColors.cardDark
        : Colors.white;

    Widget ring(Widget child) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: border, width: 1.5),
      ),
      child: ClipOval(child: child),
    );

    return Tooltip(
      message: people
          .map((p) => p.name)
          .where((n) => n.isNotEmpty)
          .join(', '),
      child: SizedBox(
        width: size + step * (count - 1),
        height: size,
        child: Stack(
          children: [
            for (var i = 0; i < shown.length; i++)
              Positioned(
                left: i * step,
                // The ring's border takes 1.5px each side.
                child: ring(_PersonAvatar(person: shown[i], diameter: size - 3)),
              ),
            if (extra > 0)
              Positioned(
                left: shown.length * step,
                child: ring(
                  Container(
                    alignment: Alignment.center,
                    color: AppColors.statusGrey,
                    child: Text(
                      '+$extra',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One assignee: their profile photo when we have it, otherwise initials on a
/// colour picked from their name (so the same person is always the same
/// colour).
///
/// Only this avatar listens for its own photo, so when the batch of photos
/// lands each avatar swaps itself and the rest of the card isn't rebuilt.
class _PersonAvatar extends StatelessWidget {
  /// Assignee to draw.
  final KanbanAssignee person;
  /// Avatar diameter in logical pixels.
  final double diameter;
  const _PersonAvatar({required this.person, required this.diameter});

  /// Background colours for initials avatars, picked by hashing the assignee's name.
  static const _palette = [
    AppColors.statusBlue,
    AppColors.statusTeal,
    AppColors.statusOrange,
    AppColors.statusGreen,
    AppColors.primary,
  ];

  @override
  Widget build(BuildContext context) {
    final id = person.userId;
    final photo = id == null
        ? null
        : context.select<TaskProvider, Uint8List?>((p) => p.avatarOf(id));

    if (photo != null) {
      return ProfileAvatar(
        bytes: photo,
        name: person.name,
        diameter: diameter,
      );
    }
    return InitialsAvatar(
      name: person.name,
      diameter: diameter,
      background: _palette[person.name.hashCode.abs() % _palette.length],
    );
  }
}

/// Odoo's state circle: empty while open, a green tick once done.
class _DoneMark extends StatelessWidget {
  /// Whether the task is done (draws the green tick).
  final bool done;
  /// Whether the dark theme colours are used.
  final bool isDark;
  const _DoneMark({required this.done, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done ? AppColors.taskDone : Colors.transparent,
        border: Border.all(
          color: done
              ? AppColors.taskDone
              : (isDark ? Colors.grey[600]! : Colors.grey[400]!),
          width: 1.5,
        ),
      ),
      child: done
          ? const Icon(Icons.check_rounded, size: 12, color: Colors.white)
          : null,
    );
  }
}
