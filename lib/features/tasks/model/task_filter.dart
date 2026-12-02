/// Filters selectable in the Tasks filter sheet, in three groups: status,
/// priority and time. They are translated into an Odoo domain by the task
/// service.
enum TaskFilterBy {
  /// Status
  openTasks,
  closedTasks,
  myTasks,
  unassigned,
  archived,
  /// Priority
  priorityHigh,
  priorityMedium,
  priorityNormal,
  /// Time
  withDeadline,
  overdue,
  dueToday,
  dueThisWeek,
}

/// How the task list / kanban can be grouped; [TaskGroupBy.none] means
/// no grouping.
enum TaskGroupBy { none, stage, assignee, project, priority, deadline }

/// Display helpers for [TaskGroupBy].
extension TaskGroupByX on TaskGroupBy {
  /// Label shown for this grouping; empty for [TaskGroupBy.none]. The stage
  /// grouping reads "Status" to match Odoo's wording.
  String get label {
    switch (this) {
      case TaskGroupBy.stage:
        return 'Status';
      case TaskGroupBy.assignee:
        return 'Assignee';
      case TaskGroupBy.project:
        return 'Project';
      case TaskGroupBy.priority:
        return 'Priority';
      case TaskGroupBy.deadline:
        return 'Deadline';
      case TaskGroupBy.none:
        return '';
    }
  }
}

