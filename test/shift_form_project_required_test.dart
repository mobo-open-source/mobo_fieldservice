import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/planning_fsm_service.dart';
import 'package:mobo_feild_service/features/shifts/model/shift_model.dart';
import 'package:mobo_feild_service/features/shifts/pages/shift_form_screen.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Odoo 20 shift form: the Project (Field Service) field is required.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final start = DateTime(2026, 11, 20, 9);
  final end = DateTime(2026, 11, 20, 13);

  Future<void> open(WidgetTester tester, ShiftModel shift) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ShiftFormScreen(shift: shift, service: _FakeService()),
      ),
    );
    await tester.pumpAndSettle();
  }

  ElevatedButton saveButton(WidgetTester tester) =>
      tester.widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Save'));

  testWidgets('a shift without a project cannot be saved', (tester) async {
    await open(
      tester,
      ShiftModel(
        id: 7,
        displayName: 'Boiler visit',
        state: ShiftState.scheduled,
        start: start,
        end: end,
      ),
    );
    expect(find.text('Select a project.'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNull);
  });

  testWidgets('a shift in the Field Service project can be saved',
      (tester) async {
    await open(
      tester,
      ShiftModel(
        id: 7,
        displayName: 'Boiler visit',
        state: ShiftState.scheduled,
        start: start,
        end: end,
        project: const ShiftRef(15, 'Field Service'),
      ),
    );
    expect(find.text('Select a project.'), findsNothing);
    expect(find.text('Field Service'), findsOneWidget);
    expect(saveButton(tester).onPressed, isNotNull);
  });
}

class _FakeService extends ShiftService {
  static const _fieldService = {'id': 15, 'name': 'Field Service'};

  @override
  Future<Set<String>> availableFields() async =>
      {'name', 'start_datetime', 'end_datetime', 'resource_ids', 'project_id'};

  @override
  Future<List<Map<String, dynamic>>> fetchResources() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchRoles() async => [];

  @override
  Future<ProjectOptions> fetchProjectOptions() async =>
      (projects: [_fieldService], preselected: _fieldService);
}
