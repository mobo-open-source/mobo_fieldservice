import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/const/required_modules.dart';

void main() {
  test('a single missing module is named with its technical name', () {
    final m = RequiredModules.notInstalled(
      const [RequiredModules.timesheets],
      feature: 'Timesheets',
    );
    expect(m, contains('"Timesheets" (hr_timesheet)'));
    expect(m, contains('not installed'));
    expect(m, contains('ask your administrator to install it'));
  });

  test('several modules are listed and pluralised', () {
    final m = RequiredModules.notInstalled(const [
      RequiredModules.timesheets,
      RequiredModules.fieldServiceTimesheet,
    ]);
    expect(m, contains('hr_timesheet'));
    expect(m, contains('planning_field_service_sale_timesheet'));
    expect(m, contains('install them'));
  });

  test('Odoo 20 timesheets need Project Forecast - Field Service - Sale', () {
    expect(RequiredModules.forTimesheets(true).map((e) => e.technical), [
      'project_timesheet_forecast_field_service_sale',
    ]);
  });

  test('Odoo 17-19 timesheets only need hr_timesheet', () {
    expect(RequiredModules.forTimesheets(false).map((e) => e.technical), [
      'hr_timesheet',
    ]);
  });

  test('field service module depends on the Odoo version', () {
    expect(RequiredModules.fieldService(true).technical, 'planning_field_service');
    expect(RequiredModules.fieldService(false).technical, 'industry_fsm');
  });

  test('models map to their module', () {
    expect(RequiredModules.forModel('hr.attendance')!.single.technical, 'hr_attendance');
    expect(RequiredModules.forModel('res.partner'), isNull);
  });
}
