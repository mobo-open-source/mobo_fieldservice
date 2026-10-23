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

enum TaskGroupBy { none, stage, assignee, project, priority, deadline }

extension TaskGroupByX on TaskGroupBy {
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

