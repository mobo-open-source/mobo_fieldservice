import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/model/project_item_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/features/dashboard/services/timesheet_service.dart';
import 'package:mobo_feild_service/features/shifts/model/shift_model.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Start Timer / Log Hours: Odoo 17-19 list tasks; Odoo 20 lists the user's
/// shifts, with a task or without (Odoo times a shift either way).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Odoo 17-19: the timer lists my Field Service (is_fsm) tasks', () {
    final domain = TimesheetService.timerTaskDomain(
      userId: 2,
      hasTemplateAncestor: true,
    );
    expect(domain, anyElement(equals(['is_fsm', '=', true])));
    expect(domain, anyElement(equals(['user_ids', 'in', [2]])));
    expect(domain, anyElement(equals(['project_id', '!=', false])));
    expect(domain, anyElement(equals(['has_template_ancestor', '=', false])));
  });

  group('Odoo 20: the timer lists my shifts', () {
    test('a list of shifts with a task can still be asked for', () {
      final domain = ShiftService.listDomain(
        available: const {'task_id', 'user_ids', 'start_datetime'},
        myUserId: 2,
        withTask: true,
      );
      expect(domain, anyElement(equals(['task_id', '!=', false])));
      expect(domain, anyElement(equals(['user_ids', '=', 2])));
    });

    test('none on a server whose shifts have no Task field', () {
      final domain = ShiftService.listDomain(
        available: const {'user_ids', 'start_datetime'},
        withTask: true,
      );
      expect(domain, anyElement(equals(['id', '=', 0])));
    });

    test('the timer asks for every one of my shifts, task or not', () {
      // What TimesheetService.fetchProjects requests: mine, no task filter.
      final domain = ShiftService.listDomain(
        available: const {'task_id', 'user_ids', 'start_datetime'},
        myUserId: 2,
      );
      expect(domain, anyElement(equals(['user_ids', '=', 2])));
      expect(domain, isNot(anyElement(equals(['task_id', '!=', false]))));
      expect(domain, isNot(anyElement(equals(['id', '=', 0]))));
    });

    test('a shift without a task is a timer choice, named by the shift', () {
      final choice = TimesheetService.timerChoice(
        ShiftModel(
          id: 301,
          displayName: 'Acme Corporation - Technician',
          state: ShiftState.scheduled,
          start: DateTime(2026, 11, 26, 9, 30),
        ),
      );
      expect(choice.id, 301, reason: 'the timer runs on the shift');
      expect(choice.isShift, isTrue);
      expect(choice.name, 'Acme Corporation - Technician');
      expect(choice.shiftName, isEmpty);
      expect(choice.stageName, 'Scheduled · Nov 26, 9:30 AM');
    });

    test('the Shift list itself still shows every shift', () {
      final domain = ShiftService.listDomain(
        available: const {'task_id', 'user_ids', 'start_datetime'},
        myUserId: 2,
      );
      expect(domain, isNot(anyElement(equals(['task_id', '!=', false]))));
    });

    test('a shift is named by its task, with status and start under it', () {
      final choice = TimesheetService.timerChoice(
        ShiftModel(
          id: 222,
          displayName: 'Theodore Gardner - Plumber',
          note: 'New new',
          state: ShiftState.inProgress,
          start: DateTime(2026, 11, 19, 6),
          project: const ShiftRef(15, 'Field Service'),
          task: const ShiftRef(158, 'Install new water heater'),
        ),
      );
      expect(choice.id, 222, reason: 'the timer runs on the shift');
      expect(choice.isShift, isTrue);
      expect(choice.name, 'Install new water heater');
      expect(choice.shiftName, 'Theodore Gardner - Plumber');
      expect(choice.stageName, 'In Progress · Nov 19, 6:00 AM');
      expect(choice.matches('gardner'), isTrue,
          reason: 'searchable by the shift name');
      expect(choice.projectName, 'Field Service');
    });
  });

  test('a shift listed by its own name does not repeat it underneath', () {
    final choice = TimesheetService.timerChoice(
      const ShiftModel(
        id: 7,
        displayName: 'Azure Interior - Technician',
        state: ShiftState.scheduled,
      ),
    );
    expect(choice.name, 'Azure Interior - Technician');
    expect(choice.shiftName, isEmpty);
  });

  group('a running timer knows whether it is on a task or a shift', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('task 158 running is not shift 158 running', () {
      final tp = TimesheetProvider();
      addTearDown(tp.dispose);
      tp.startGlobalTimer(
        const ProjectItem(id: 158, name: 'Install heater', projectName: 'FS'),
        900,
      );
      expect(tp.isRunningOn(158), isTrue);
      expect(tp.isRunningOn(158, shift: true), isFalse);
      tp.clearGlobalTimer();

      tp.startGlobalTimer(
        const ProjectItem(
          id: 158,
          name: 'Acme - Plumber',
          projectName: 'FS',
          isShift: true,
        ),
        901,
      );
      expect(tp.isRunningOn(158, shift: true), isTrue);
      expect(tp.isRunningOn(158), isFalse);
      tp.clearGlobalTimer();
    });
  });
}
