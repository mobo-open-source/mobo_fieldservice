/// Task and timesheet figures for one assignee, shown on the assignee detail screen.
class EmployeeStats {
  /// All field service tasks assigned to the person.
  final int assignedTasks;
  /// Assigned tasks that are still open.
  final int activeTasks;
  /// Assigned tasks that are done.
  final int completedTasks;
  /// Assigned tasks that were cancelled.
  final int cancelledTasks;
  /// Total hours logged on field service work.
  final double totalHours;
  /// Hours logged on field service work since the start of the current month.
  final double thisMonthHours;

  const EmployeeStats({
    required this.assignedTasks,
    required this.activeTasks,
    required this.completedTasks,
    required this.cancelledTasks,
    required this.totalHours,
    required this.thisMonthHours,
  });

  /// Creates stats with every figure at zero.
  const EmployeeStats.empty()
      : assignedTasks = 0,
        activeTasks = 0,
        completedTasks = 0,
        cancelledTasks = 0,
        totalHours = 0,
        thisMonthHours = 0;
}
