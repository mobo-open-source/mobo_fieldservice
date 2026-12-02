import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/const/required_modules.dart';
import 'package:mobo_feild_service/core/exceptions/odoo_error_mapper.dart';
import 'package:mobo_feild_service/core/services/planning_fsm_service.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:mobo_feild_service/features/timesheet/services/timesheet_list_service.dart';
import 'package:mobo_feild_service/shared/widgets/errors/common_error_widget.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// What the Timesheet, Shift and Assignees screens say when a load fails --
/// after a company switch, or on a server missing a module.
void main() {
  OdooException odoo(String message) => OdooException({
    'code': 200,
    'message': 'Odoo Server Error',
    'data': {'name': 'odoo.exceptions.AccessError', 'message': message},
  });

  group('OdooErrorMapper', () {
    test('a company the user can no longer use', () {
      final e = odoo('Access to unauthorized or invalid companies.');
      expect(OdooErrorMapper.isCompanyError(e), isTrue);
      expect(OdooErrorMapper.toUserMessage(e), OdooErrorMapper.companyMessage);
    });

    test('a record of a company that is not selected (multi-company rule)',
        () {
      final e = odoo(
        "Due to security restrictions, you are not allowed to access "
        "'Shift' (planning.slot) records.\n\nThis restriction is due to "
        "the following rules:\n- Planning: multi-company",
      );
      expect(OdooErrorMapper.toUserMessage(e), OdooErrorMapper.companyMessage);
    });

    test('a field from a module that is not installed', () {
      // A field with no known module: named, with the model.
      final msg = OdooErrorMapper.toUserMessage(
        odoo("Invalid field 'x_rating' on model 'planning.slot'"),
      );
      expect(OdooErrorMapper.isModuleMessage(msg), isTrue);
      expect(msg, contains('x_rating'));
      expect(msg, contains('planning.slot'));
    });

    test("Odoo 20's wording names the module that adds the field", () {
      // Exactly what a database without Project Planning answered.
      final e = OdooException({
        'code': 0,
        'message': 'Odoo Server Error',
        'data': {
          'name': 'builtins.ValueError',
          'message': "Invalid field 'project_id' on 'planning.slot'",
        },
      });
      expect(OdooErrorMapper.invalidField(e),
          (field: 'project_id', model: 'planning.slot'));
      final msg = OdooErrorMapper.toUserMessage(e);
      expect(OdooErrorMapper.isModuleMessage(msg), isTrue);
      expect(msg, contains('project_forecast'));
    });

    test('a model from a module that is not installed', () {
      final msg = OdooErrorMapper.toUserMessage(
        Exception("KeyError: 'account.analytic.line'"),
      );
      expect(OdooErrorMapper.isModuleMessage(msg), isTrue);
      expect(msg, contains('hr_timesheet'));
    });

    test('no connection', () {
      expect(
        OdooErrorMapper.toUserMessage(
          const SocketException('Failed host lookup'),
        ),
        startsWith('Cannot reach the server'),
      );
    });

    test("anything else: Odoo's own message, not a generic one", () {
      expect(
        OdooErrorMapper.toUserMessage(
          OdooException({
            'message': 'Odoo Server Error',
            'data': {'message': 'The end must be after the start.'},
          }),
        ),
        'The end must be after the start.',
      );
    });
  });

  group('a shift read Odoo refuses for a missing field', () {
    Exception invalid(String model) =>
        Exception("ValueError: Invalid field 'project_id' on '$model'");

    test('is tried once more with a fresh field list', () async {
      var calls = 0;
      final result = await ShiftService.withFreshSlotFields(() async {
        calls++;
        if (calls == 1) throw invalid('planning.slot');
        return 'shifts';
      });
      expect(result, 'shifts');
      expect(calls, 2);
    });

    test('only once', () async {
      var calls = 0;
      await expectLater(
        ShiftService.withFreshSlotFields<String>(() async {
          calls++;
          throw invalid('planning.slot');
        }),
        throwsA(isA<Exception>()),
      );
      expect(calls, 2);
    });

    test('other errors are not retried', () async {
      var calls = 0;
      await expectLater(
        ShiftService.withFreshSlotFields<String>(() async {
          calls++;
          throw invalid('project.task');
        }),
        throwsA(isA<Exception>()),
      );
      expect(calls, 1);
    });
  });

  group('Odoo 20 Timesheet screen', () {
    test('only the Field Service project', () {
      expect(
        TimesheetListService.odoo20BaseDomain(
          userId: 2,
          fieldServiceProjectIds: [15],
        ),
        [
          ['project_id', 'in', [15]],
          ['user_id', '=', 2],
        ],
      );
    });

    test('without a Field Service project: nothing, not every line', () {
      expect(
        TimesheetListService.odoo20BaseDomain(
          userId: 2,
          fieldServiceProjectIds: const [],
        ),
        [
          ['project_id', 'in', <int>[]],
          ['user_id', '=', 2],
        ],
      );
    });

    test("each selected company's Field Service project, once", () {
      expect(
        PlanningFsmService.projectIdsFrom([
          {'id': 1, 'planning_project_id': [15, 'Field Service']},
          {'id': 2, 'planning_project_id': [15, 'Field Service']},
          {'id': 3, 'planning_project_id': [21, 'Field Service (BE)']},
          {'id': 4, 'planning_project_id': false},
        ]),
        [15, 21],
      );
      expect(PlanningFsmService.projectIdsFrom(null), isEmpty);
    });

    test('needs Project Forecast - Field Service - Sale', () {
      final module = RequiredModules.forTimesheets(true).single;
      expect(module.technical, 'project_timesheet_forecast_field_service_sale');
      final msg = RequiredModules.notInstalled(
        RequiredModules.forTimesheets(true),
        feature: 'Timesheets',
      );
      expect(msg, contains('"Project Forecast - Field Service - Sale"'));
      expect(msg, contains('project_timesheet_forecast_field_service_sale'));
    });
  });

  test('the timer names Project Planning when shifts have no Task', () {
    final msg = RequiredModules.notInstalled(
      const [RequiredModules.projectPlanning],
      feature: 'Starting a timer on a shift with a task',
    );
    expect(msg, contains('project_forecast'));
    expect(OdooErrorMapper.isModuleMessage(msg), isTrue);
  });

  group('CommonErrorWidget.forError titles the failure', () {
    Future<void> show(WidgetTester tester, Object error) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommonErrorWidget.forError(
            title: 'Failed to Load Shifts',
            error: error,
            onRetry: () {},
          ),
        ),
      ),
    );

    testWidgets('a missing module', (tester) async {
      await show(tester, odoo("Invalid field 'task_id' on model 'planning.slot'"));
      expect(find.text('Module Not Installed'), findsOneWidget);
      expect(find.textContaining('Missing Module'), findsNothing,
          reason: 'the title already says it');
    });

    testWidgets('the selected companies', (tester) async {
      await show(tester, odoo('Access to unauthorized or invalid companies.'));
      expect(find.text('Company Not Selected'), findsOneWidget);
    });

    testWidgets('anything else keeps the screen title', (tester) async {
      await show(tester, Exception('boom'));
      expect(find.text('Failed to Load Shifts'), findsOneWidget);
    });
  });
}
