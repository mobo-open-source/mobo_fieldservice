import 'package:intl/intl.dart';

import 'task_filter.dart';
import 'task_model.dart';

/// One column of the Task kanban board.
class KanbanColumn {
  /// Stable identity (used as the widget key): the day for a date column,
  /// the group label otherwise.
  final String key;

  /// What the column header shows, e.g. `20 Nov 2026`, `None`, `In Progress`.
  final String label;

  /// Cards in this column, already sorted with [compareKanbanCards].
  final List<TaskModel> tasks;

  /// Creates a column from its key, label and tasks.
  const KanbanColumn({
    required this.key,
    required this.label,
    required this.tasks,
  });

  /// Tasks already finished, for the thin progress bar under the header.
  int get doneCount => tasks.where(isTaskDone).length;
}

/// Whether a task is finished, as Odoo decides it: its state (Odoo 17+),
/// which "Mark as Done" sets while leaving the stage where it was -- Odoo's
/// kanban ticks the card's state circle whatever column it sits in. Odoo 16
/// has no state, so its Done stage decides. A cancelled task is not "done".
bool isTaskDone(TaskModel t) {
  // Odoo 17+: the state says it (Mark as Done leaves the stage alone).
  if (t.state.isNotEmpty) return t.isDone;
  final s = t.stageName.toLowerCase();
  return s.contains('done') || s.contains('complete');
}

/// The header label of a date column, as Odoo's own kanban prints it
/// (`06 Nov 2026`).
String kanbanDayLabel(DateTime day) => DateFormat('dd MMM yyyy').format(day);

/// Cards within a column, in Odoo's own order for `project.task`
/// (`priority desc, sequence, id desc`).
int compareKanbanCards(TaskModel a, TaskModel b) {
  final byPriority = b.priority.compareTo(a.priority);
  if (byPriority != 0) return byPriority;
  final bySequence = a.sequence.compareTo(b.sequence);
  if (bySequence != 0) return bySequence;
  return b.id.compareTo(a.id);
}

/// Odoo's default Field Service board: one column per planned start day,
/// earliest first, with tasks that have no planned date in a leading
/// **None** column (exactly where Odoo puts it).
///
/// Grouping is done here, on the tasks already fetched, instead of asking the
/// server with `read_group(planned_date_begin:day)`: that call's signature
/// differs between Odoo 17, 18 and 19 (19 deprecates it) and Odoo 20's visits
/// are `planning.slot` records with no such field at all. [TaskModel] already
/// carries a normalised start for all of them, so this one routine serves
/// every version.
///
/// The day is the device's local day, which is the user's day -- the same one
/// Odoo's web client groups by.
List<KanbanColumn> buildDateColumns(List<TaskModel> tasks) {
  final byDay = <DateTime, List<TaskModel>>{};
  final unscheduled = <TaskModel>[];
  for (final t in tasks) {
    final start = t.plannedDateBegin;
    if (start == null) {
      unscheduled.add(t);
      continue;
    }
    final day = DateTime(start.year, start.month, start.day);
    (byDay[day] ??= []).add(t);
  }

  final days = byDay.keys.toList()..sort();
  return [
    if (unscheduled.isNotEmpty)
      KanbanColumn(
        key: 'none',
        label: 'None',
        tasks: [...unscheduled]..sort(compareKanbanCards),
      ),
    for (final day in days)
      KanbanColumn(
        key: day.toIso8601String(),
        label: kanbanDayLabel(day),
        tasks: [...byDay[day]!]..sort(compareKanbanCards),
      ),
  ];
}

/// Columns for a user-chosen "Group by" (the same grouping the list view
/// uses), in the order Odoo would show them: stages by their sequence,
/// deadlines from "No Deadline" through "Later", priority high to low, and
/// people / projects alphabetically with the empty bucket last.
///
/// [grouped] is the provider's own grouping (so both views always agree on
/// what a group is); [stageOrder] is the stage names in sequence order.
List<KanbanColumn> buildGroupColumns(
  TaskGroupBy groupBy,
  Map<String, List<TaskModel>> grouped, {
  List<String> stageOrder = const [],
}) {
  final keys = grouped.keys.toList();

  // Sort position of a column key for the current grouping.
  int rank(String k) {
    switch (groupBy) {
      case TaskGroupBy.stage:
        final i = stageOrder.indexOf(k);
        return i < 0 ? stageOrder.length : i;
      case TaskGroupBy.deadline:
        const order = [
          'No Deadline',
          'Overdue',
          'Today',
          'This Week',
          'This Month',
          'Later',
        ];
        final i = order.indexOf(k);
        return i < 0 ? order.length : i;
      case TaskGroupBy.priority:
        final tasks = grouped[k] ?? const <TaskModel>[];
        final top = tasks.isEmpty
            ? 0
            : tasks.map((t) => t.priority).reduce((a, b) => a > b ? a : b);
        return -top; // higher priority first
      case TaskGroupBy.assignee:
      case TaskGroupBy.project:
        return (k == 'Unassigned' || k == 'No Project') ? 1 : 0;
      case TaskGroupBy.none:
        return 0;
    }
  }

  keys.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    if (byRank != 0) return byRank;
    return a.toLowerCase().compareTo(b.toLowerCase());
  });

  return [
    for (final k in keys)
      KanbanColumn(
        key: k,
        label: k.trim().isEmpty ? 'None' : k.trim(),
        tasks: [...grouped[k]!]..sort(compareKanbanCards),
      ),
  ];
}

/// One person assigned to a card.
class KanbanAssignee {
  /// The `res.users` id -- what the profile photo is looked up by. Null when
  /// the id can't be matched to this name with certainty (see
  /// [kanbanAssigneesOf]), in which case the card shows initials.
  final int? userId;

  /// Display name; empty when only the id is known.
  final String name;

  /// Creates an assignee; [userId] may be null when it cannot be matched to
  /// [name] with certainty.
  const KanbanAssignee({this.userId, required this.name});
}

/// The people on a task, each with the user id their photo is fetched by.
///
/// A task carries its assignees twice: as ids (`user_ids`) and as one
/// comma-joined string of names. They are paired by position, but only when
/// the two lists are the same length -- if a name couldn't be resolved (or one
/// contains a comma) the positions no longer line up, and guessing would put
/// someone else's face on the card. In that case the names are used alone and
/// the card falls back to initials, which are always right.
List<KanbanAssignee> kanbanAssigneesOf(TaskModel t) {
  final names = t.assigneeName
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final ids = t.assigneeIds;

  if (ids.length == names.length) {
    return [
      for (var i = 0; i < ids.length; i++)
        KanbanAssignee(userId: ids[i], name: names[i]),
    ];
  }
  // Names failed to resolve altogether: the ids are still enough for photos.
  if (names.isEmpty) {
    return [for (final id in ids) KanbanAssignee(userId: id, name: '')];
  }
  return [for (final n in names) KanbanAssignee(name: n)];
}

/// Splits [TaskModel.tagNames] (Odoo gives them comma-joined) into labels.
List<String> kanbanTagsOf(TaskModel t) => t.tagNames
    .split(',')
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty)
    .toList();
