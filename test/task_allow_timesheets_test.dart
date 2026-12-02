import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';

Map<String, dynamic> _row(Map<String, dynamic> extra) => {
  'id': 1,
  'name': 'Task',
  ...extra,
};

void main() {
  group('TaskModel.allowTimesheets', () {
    test('follows the project setting, not the timer-display flag', () {
      // Odoo switched the timer buttons off, but the project still allows
      // timesheets: the Timesheet tab must keep offering "Add".
      final task = TaskModel.fromMap(
        _row({'display_timesheet_timer': false, 'allow_timesheets': true}),
      );
      expect(task.displayTimesheetTimer, isFalse);
      expect(task.allowTimesheets, isTrue);
    });

    test('is off when the project does not allow timesheets', () {
      final task = TaskModel.fromMap(
        _row({'display_timesheet_timer': true, 'allow_timesheets': false}),
      );
      expect(task.allowTimesheets, isFalse);
    });

    test('servers that do not report it keep following the timer flag', () {
      expect(
        TaskModel.fromMap(_row({'display_timesheet_timer': false}))
            .allowTimesheets,
        isFalse,
      );
      expect(TaskModel.fromMap(_row({})).allowTimesheets, isTrue);
    });
  });
}
