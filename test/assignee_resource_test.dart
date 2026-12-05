import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/employee/model/employee_model.dart';

void main() {
  resourceLeafTests();
  test('a Planning resource keeps its resource and employee ids', () {
    final a = AssigneeModel.fromMap({
      'id': 12,
      'name': 'Jeffrey Kelly',
      'job_title': 'Technician',
      'resource_id': 12,
      'employee_id': 5,
      'is_material': false,
    });
    expect(a.resourceId, 12);
    expect(a.employeeId, 5);
    expect(a.isMaterial, isFalse);
    expect(a.copyWithAvatar([1, 2]).resourceId, 12);
  });

  test('equipment is flagged as material and a user has no resource id', () {
    final crane = AssigneeModel.fromMap({
      'id': 30,
      'name': 'Crane 1',
      'is_material': true,
      'resource_id': 30,
    });
    expect(crane.isMaterial, isTrue);

    final user = AssigneeModel.fromMap({'id': 2, 'name': 'Marc Demo'});
    expect(user.resourceId, isNull);
    expect(user.isMaterial, isFalse);
  });

  // Odoo 17-19: "My Tasks" grouped by assignee has a group per person and an
  // "Unassigned" one; the app lists the same, and the tile counts and task lists
  // behind each entry use one leaf.
  test('a user picks their tasks; Unassigned picks the tasks nobody has', () {
    expect(userLeaf(2), [
      'user_ids',
      'in',
      [2],
    ]);
    expect(userLeaf(kUnassignedUserId), ['user_ids', '=', false]);

    final none = AssigneeModel.fromMap({
      'id': kUnassignedUserId,
      'name': 'Unassigned',
    });
    expect(none.isUnassigned, isTrue);
    expect(none.isOpenShifts, isFalse);
    expect(AssigneeModel.fromMap({'id': 2, 'name': 'Marc'}).isUnassigned, isFalse);
    // A Planning resource that happens to have the same number is not it.
    expect(
      AssigneeModel.fromMap({
        'id': kUnassignedUserId,
        'name': 'x',
        'resource_id': 5,
      }).isUnassigned,
      isFalse,
    );
  });
}

void resourceLeafTests() {
  test('a resource picks its visits; Open Shifts picks the unassigned ones', () {
    expect(resourceLeaf(12), [
      'resource_ids',
      'in',
      [12],
    ]);
    expect(resourceLeaf(kOpenShiftsResourceId), ['resource_ids', '=', false]);
    final open = AssigneeModel.fromMap({
      'id': kOpenShiftsResourceId,
      'name': 'Open Shifts',
      'resource_id': kOpenShiftsResourceId,
    });
    expect(open.isOpenShifts, isTrue);
  });
}
