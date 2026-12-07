import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/widgets/detail/timesheet_content.dart';

/// Odoo 20 Create Task: timesheet lines typed in before the task exists are
/// saved with it, as the web task form's Timesheets tab does.
void main() {
  final line = PendingTimesheetLine(
    employeeId: 7,
    employeeName: 'Mitchell Admin',
    date: DateTime(2026, 11, 18, 15, 40),
    description: '  Replaced the valve  ',
    hours: 1.5,
  );

  test('becomes an account.analytic.line of the new task', () {
    expect(line.toVals(projectId: 5), {
      'date': '2026-11-18',
      'name': 'Replaced the valve',
      'unit_amount': 1.5,
      'project_id': 5,
      'employee_id': 7,
    });
  });

  test('a line without an employee lets Odoo pick the user\'s own', () {
    final mine = PendingTimesheetLine(
      employeeId: null,
      employeeName: '',
      date: DateTime(2026, 11, 18),
      description: '',
      hours: 0.25,
    );
    final vals = mine.toVals(projectId: 5);
    expect(vals.containsKey('employee_id'), isFalse);
    expect(vals['name'], '', reason: 'Odoo writes "/" for a blank one');
    expect(mine.durationLabel, '15m');
  });

  test('editing a line round-trips through the entry sheet', () {
    expect(line.toSheetEntry(), {
      'id': 0,
      'name': '  Replaced the valve  ',
      'unit_amount': 1.5,
      'date': '2026-11-18',
      'employee_id': [7, 'Mitchell Admin'],
    });
    expect(line.dateLabel, 'Nov 18, 2026');
    expect(line.durationLabel, '1h 30m');
  });
}
