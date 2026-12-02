/// The pseudo-assignee for shifts nobody is assigned to: Odoo's list shows
/// them as the "Open Shifts" group, so the app lists them too.
const int kOpenShiftsResourceId = -1;

/// The pseudo-assignee for tasks nobody is assigned to on Odoo 17-19: Odoo's
/// "My Tasks" list grouped by assignee shows them as the "Unassigned" group, so
/// the app lists them too.
const int kUnassignedUserId = -2;

/// The domain leaf that picks one assignee's tasks on Odoo 17-19 (a user, or
/// the tasks with no assignee).
List<dynamic> userLeaf(int userId) => userId == kUnassignedUserId
    ? ['user_ids', '=', false]
    : [
        'user_ids',
        'in',
        [userId],
      ];

/// The domain leaf that picks one assignee's visits on Odoo 20.
List<dynamic> resourceLeaf(int resourceId) =>
    resourceId == kOpenShiftsResourceId
    ? ['resource_ids', '=', false]
    : [
        'resource_ids',
        'in',
        [resourceId],
      ];

/// A person or resource that field service work can be assigned to.
///
/// On Odoo 17-19 this is an internal user; on Odoo 20 it is a Planning resource
/// (see [resourceId]). It also doubles as the pseudo-entries for open shifts and
/// unassigned tasks.
class AssigneeModel {
  /// Id of the user (Odoo 17-19) or resource (Odoo 20), or one of the pseudo-assignee ids.
  final int id;
  /// Display name.
  final String name;
  /// Contact email, empty when unknown.
  final String email;
  /// Contact phone number, empty when unknown.
  final String phone;
  /// Job title from the linked employee, empty when unknown.
  final String jobTitle;
  /// Department name from the linked employee, empty when unknown.
  final String department;
  /// Manager name from the linked employee, empty when unknown.
  final String manager;
  /// Raw image bytes of the avatar; empty when there is no photo.
  final List<int> avatar;

  /// Odoo 20 Planning assigns visits to *resources* (people, with or without
  /// a login, and equipment), not to users: this is the `resource.resource`
  /// id (then [id] is the same). Null on Odoo 17-19, where [id] is a user.
  final int? resourceId;

  /// The linked `hr.employee` (Odoo 20), used for timesheet hours.
  final int? employeeId;

  /// The resource is equipment (a crane, a laptop...), not a person.
  final bool isMaterial;

  /// Whether this is the "Open Shifts" pseudo-entry (see [kOpenShiftsResourceId]).
  bool get isOpenShifts => resourceId == kOpenShiftsResourceId;

  /// The "Unassigned" entry of Odoo 17-19 (see [kUnassignedUserId]).
  bool get isUnassigned => resourceId == null && id == kUnassignedUserId;

  const AssigneeModel({
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.jobTitle,
    required this.department,
    required this.manager,
    required this.avatar,
    this.resourceId,
    this.employeeId,
    this.isMaterial = false,
  });

  /// Builds an assignee from a flat map of already-resolved values.
  ///
  /// Non-string or `'false'` text fields (Odoo's empty value) become empty strings;
  /// the avatar starts empty and is attached with [copyWithAvatar].
  factory AssigneeModel.fromMap(Map<String, dynamic> m) {
    String str(dynamic v) => (v is String && v != 'false') ? v : '';

    return AssigneeModel(
      id: (m['id'] as num).toInt(),
      name: str(m['name']),
      email: str(m['email']),
      phone: str(m['phone']),
      jobTitle: str(m['job_title']),
      department: str(m['department']),
      manager: str(m['manager']),
      avatar: [],
      resourceId: (m['resource_id'] as num?)?.toInt(),
      employeeId: (m['employee_id'] as num?)?.toInt(),
      isMaterial: m['is_material'] == true,
    );
  }

  /// Returns a copy of this assignee carrying the avatar image [bytes].
  AssigneeModel copyWithAvatar(List<int> bytes) => AssigneeModel(
    id: id,
    name: name,
    email: email,
    phone: phone,
    jobTitle: jobTitle,
    department: department,
    manager: manager,
    avatar: bytes,
    resourceId: resourceId,
    employeeId: employeeId,
    isMaterial: isMaterial,
  );
}
