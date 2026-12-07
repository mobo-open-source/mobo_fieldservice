import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';
import 'package:mobo_feild_service/features/tasks/pages/edit_task_screen.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The Edit Task form, against a fake server.
class _FakeTasks extends TaskService {
  @override
  Future<List<Map<String, dynamic>>> fetchProjects() async => [
    {'id': 15, 'name': 'Field Service'},
  ];

  @override
  Future<List<Map<String, dynamic>>> fetchWorksheetTemplates() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchUsers() async => [
    {'id': 2, 'name': 'Mitchell Admin'},
  ];

  @override
  Future<List<Map<String, dynamic>>> fetchTags() async => [];

  @override
  Future<({bool worksheetEnabled, bool warrantyEnabled})>
  fetchFsmSettings() async => (worksheetEnabled: false, warrantyEnabled: false);

  @override
  Future<int> maxPriorityForServer() async => 1;

  @override
  Future<List<Map<String, dynamic>>> fetchStageObjects({int? projectId}) async {
    // The stage arrives after the rest of the form.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return [
      {'id': 1, 'name': 'New'},
      {'id': 2, 'name': 'Done'},
    ];
  }
}

TaskModel _task() => const TaskModel(
  id: 7,
  name: 'ner',
  projectName: 'Field Service',
  projectId: 15,
  stageName: 'New',
  stageId: 1,
  assigneeName: 'Mitchell Admin',
  assigneeIds: [2],
  createDate: '',
  partnerName: 'Acme Corporation',
  partnerId: 9,
  partnerStreet: '',
  partnerCity: '',
  partnerCountry: '',
  partnerPhone: '',
  scheduledStart: '',
  scheduledEnd: '',
  deadline: '',
  priority: 1,
  // Odoo keeps the description as HTML; the form shows it as text.
  description: '<p>Check the boiler</p>',
  allocatedHours: 2,
  effectiveHours: 0,
  remainingHours: 0,
  tagNames: '',
  underWarranty: false,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        EditTaskScreen(task: _task(), service: _FakeTasks()),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await tester.pumpAndSettle();
  }

  testWidgets('back without editing anything just leaves', (tester) async {
    await open(tester);
    expect(find.byType(EditTaskScreen), findsOneWidget);

    await back(tester);

    expect(find.text('Discard Changes?'), findsNothing);
    expect(find.byType(EditTaskScreen), findsNothing);
  });

  testWidgets('back before the stage has arrived just leaves', (tester) async {
    await open(tester);
    // Stages are still on their way (see _FakeTasks.fetchStageObjects).
    await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await tester.pump();
    expect(find.text('Discard Changes?'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a real edit still asks before discarding it', (tester) async {
    await open(tester);
    await tester.enterText(find.widgetWithText(TextField, 'ner'), 'ner 2');
    await tester.pump();

    await back(tester);

    expect(find.text('Discard Changes?'), findsOneWidget);
    expect(find.byType(EditTaskScreen), findsOneWidget);
  });
}
