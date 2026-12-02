/// Task counts shown in the dashboard statistics grid.
class TaskStats {
  /// Field service tasks assigned to the user that are still open.
  final int activeTasks;
  /// All field service tasks assigned to the user.
  final int assignedTasks;
  /// Field service tasks assigned to the user that are closed (the same "Closed" filter the task list uses).
  final int completedTasks;
  /// All field service tasks, whoever they are assigned to.
  final int totalTasks;

  const TaskStats({
    required this.activeTasks,
    required this.assignedTasks,
    required this.completedTasks,
    required this.totalTasks,
  });

  /// A zeroed instance, used before any data has loaded.
  const TaskStats.empty()
    : activeTasks = 0,
      assignedTasks = 0,
      completedTasks = 0,
      totalTasks = 0;

  // Value equality, so a background refresh that returns the same counts can
  // skip the rebuild.
  @override
  bool operator ==(Object other) =>
      other is TaskStats &&
      other.activeTasks == activeTasks &&
      other.assignedTasks == assignedTasks &&
      other.completedTasks == completedTasks &&
      other.totalTasks == totalTasks;

  @override
  int get hashCode =>
      Object.hash(activeTasks, assignedTasks, completedTasks, totalTasks);
}
