/// Filters available on the assignee list.
enum AssigneeFilterBy {
  /// Only people in the signed-in user's department.
  myDepartment,
  /// Only people who report to the signed-in user.
  myTeam,
  /// Show archived assignees instead of active ones.
  archived,
}

/// Fields the assignee list can be grouped by.
enum AssigneeGroupBy {
  /// No grouping.
  none,
  /// Group by department.
  department,
  /// Group by job title.
  jobTitle,
  /// Group by manager.
  manager;

  /// Human-readable name of the grouping, shown in the UI.
  String get label => switch (this) {
        AssigneeGroupBy.none => 'None',
        AssigneeGroupBy.department => 'Department',
        AssigneeGroupBy.jobTitle => 'Job Title',
        AssigneeGroupBy.manager => 'Manager',
      };
}
