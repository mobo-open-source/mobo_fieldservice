import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/planning_fsm_service.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';

/// The Project field of a new task / shift offers only Field Service
/// projects and starts on the one Odoo itself would fill in.
void main() {
  group('Odoo 17-19: TaskService.defaultFieldServiceProject', () {
    final us = {
      'id': 3,
      'name': 'Field Service - My US Company',
      'company_id': [1, 'My US Company'],
    };
    final be = {
      'id': 7,
      'name': 'Field Service - My Belgian Company',
      'company_id': [2, 'My Belgian Company'],
    };

    test("picks the current company's Field Service project (web default)",
        () {
      expect(TaskService.defaultFieldServiceProject([us, be], 2), same(be));
      expect(TaskService.defaultFieldServiceProject([us, be], 1), same(us));
    });

    test('falls back to the first one in project order', () {
      expect(TaskService.defaultFieldServiceProject([us, be], 9), same(us));
      expect(TaskService.defaultFieldServiceProject([us, be], null), same(us));
      final shared = {'id': 4, 'name': 'Field Service', 'company_id': false};
      expect(TaskService.defaultFieldServiceProject([shared], 1), same(shared));
    });

    test('nothing to pick without a Field Service project', () {
      expect(TaskService.defaultFieldServiceProject([], 1), isNull);
    });
  });

  group("Odoo 20: the company's Field Service project", () {
    test('read from res.company.planning_project_id', () {
      expect(
        PlanningFsmService.fieldServiceProjectFrom([15, 'Field Service']),
        {'id': 15, 'name': 'Field Service'},
      );
    });

    test('none when the setting is empty', () {
      expect(PlanningFsmService.fieldServiceProjectFrom(false), isNull);
      expect(PlanningFsmService.fieldServiceProjectFrom(null), isNull);
      expect(PlanningFsmService.fieldServiceProjectFrom(<dynamic>[]), isNull);
    });
  });
}
