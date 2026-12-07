/// A task or Odoo 20 shift offered in the timer's task picker.
class ProjectItem {
  /// Record id of the task or shift (see [isShift]).
  final int id;
  /// Task name.
  final String name;
  /// Display name of the project, or empty.
  final String projectName;
  /// Display name of the stage, or empty.
  final String stageName;

  /// Odoo 20: [id] is a shift (`planning.slot`) -- the Shift details page
  /// times the shift itself. Otherwise a `project.task`, as everywhere the
  /// timer lists tasks. A task and a shift can share an id number, so a
  /// running timer is matched on both.
  final bool isShift;

  /// Odoo 20: the shift's own name (customer, role ...), shown in small text
  /// under the task name it is listed by. Empty for a task.
  final String shiftName;

  const ProjectItem({
    required this.id,
    required this.name,
    required this.projectName,
    this.stageName = '',
    this.isShift = false,
    this.shiftName = '',
  });

  /// Whether [query] (lower-case) is in its name, project or shift name.
  bool matches(String query) =>
      name.toLowerCase().contains(query) ||
      projectName.toLowerCase().contains(query) ||
      shiftName.toLowerCase().contains(query);

  /// Creates an item from an Odoo record map, reading names from the `project_id` and `stage_id` many2one values.
  factory ProjectItem.fromMap(Map<String, dynamic> map) {
    String rel(dynamic v) {
      if (v == false || v == null) return '';
      if (v is List && v.length == 2) return v[1].toString();
      return v.toString();
    }

    return ProjectItem(
      id: (map['id'] as num).toInt(),
      name: map['name']?.toString() ?? '',
      projectName: rel(map['project_id']),
      stageName: rel(map['stage_id']),
    );
  }
}
