import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/fsm_gateway.dart';
import 'package:mobo_feild_service/features/dashboard/model/project_item_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/features/dashboard/services/timesheet_service.dart';
import 'package:mobo_feild_service/features/dashboard/widget/project_picker_sheet.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Dashboard > Start Timer > Select Task: the search box. Shared by Odoo
/// 17-19 (tasks) and Odoo 20 (shifts) -- both filter the loaded list here.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(FsmGateway.reset);

  Future<TimesheetProvider> open(WidgetTester tester) async {
    final provider = TimesheetProvider(service: _TwoTasks());
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<TimesheetProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => ProjectPickerSheet.show(context),
                child: const Text('Start Timer'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Start Timer'));
    await tester.pumpAndSettle();
    return provider;
  }

  Finder field() => find.byType(TextField);

  /// A task in the list (not the search box, which may hold the same text).
  Finder tile(String name) => find.descendant(
    of: find.byType(ListView),
    matching: find.text(name),
  );

  testWidgets('deleting the search shows every task again, straight away',
      (tester) async {
    await open(tester);
    expect(tile('test 11'), findsOneWidget);
    expect(tile('Latest'), findsOneWidget);

    await tester.enterText(field(), 'Lat');
    await tester.pump();
    expect(tile('test 11'), findsNothing);
    expect(tile('Latest'), findsOneWidget);

    await tester.enterText(field(), '');
    await tester.pump();
    expect(tile('test 11'), findsOneWidget);
    expect(tile('Latest'), findsOneWidget);
  });

  testWidgets('a search left from the last time does not filter a new sheet',
      (tester) async {
    final provider = await open(tester);
    await tester.enterText(field(), 'Latest');
    // As a person would: the search has long taken effect before the tap.
    await tester.pump(const Duration(seconds: 1));

    // Pick the task: the sheet closes with the search still in the box.
    await tester.tap(tile('Latest'));
    await tester.pumpAndSettle();
    expect(find.text('Select Task'), findsNothing);

    await tester.tap(find.text('Start Timer'));
    await tester.pumpAndSettle();
    expect(provider.query, isEmpty);
    expect(tile('test 11'), findsOneWidget);
    expect(tile('Latest'), findsOneWidget);
  });

  testWidgets('Odoo 17-19 picks a task', (tester) async {
    await open(tester);
    expect(find.text('Select Task'), findsOneWidget);
    expect(find.text('Choose a task to start the timer'), findsOneWidget);
    expect(find.text('Search tasks...'), findsOneWidget);
  });

  testWidgets('Odoo 20 lists shifts, so it picks a shift', (tester) async {
    FsmGateway.debugSetPlanning(true);
    await open(tester);
    expect(find.text('Select Shift'), findsOneWidget);
    expect(find.text('Choose a shift to start the timer'), findsOneWidget);
    expect(find.text('Search shifts...'), findsOneWidget);
    expect(find.text('Select Task'), findsNothing);

    // The shift's own name, in small text under its task.
    expect(tile('Install heater'), findsOneWidget);
    expect(tile('Acme Corporation - Plumber'), findsOneWidget);

    // ...and it can be searched for.
    await tester.enterText(field(), 'acme');
    await tester.pump();
    expect(tile('Install heater'), findsOneWidget);
    expect(tile('Latest'), findsNothing);
  });

  testWidgets('the clear button shows every task again', (tester) async {
    await open(tester);
    await tester.enterText(field(), 'test 1');
    await tester.pump();
    expect(tile('Latest'), findsNothing);

    await tester.tap(find.byType(IconButton).last);
    await tester.pump();
    expect(tile('test 11'), findsOneWidget);
    expect(tile('Latest'), findsOneWidget);
  });
}

class _TwoTasks extends TimesheetService {
  @override
  Future<List<ProjectItem>> fetchProjects() async => const [
    ProjectItem(
      id: 1,
      name: 'test 11',
      projectName: 'Field Service',
      stageName: 'New',
    ),
    ProjectItem(
      id: 2,
      name: 'Latest',
      projectName: 'Field Service',
      stageName: 'New',
    ),
    ProjectItem(
      id: 3,
      name: 'Install heater',
      projectName: 'Field Service',
      stageName: 'Scheduled',
      isShift: true,
      shiftName: 'Acme Corporation - Plumber',
    ),
  ];
}
