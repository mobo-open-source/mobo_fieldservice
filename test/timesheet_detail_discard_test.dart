import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/timesheet/model/timesheet_entry_model.dart';
import 'package:mobo_feild_service/features/timesheet/pages/timesheet_detail_screen.dart';

/// Edit Timesheet: back without editing must not ask to discard anything.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Speech recognition is not available in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugin.csdcorp.com/speech_to_text'),
          (_) async => false,
        );
  });

  TimesheetEntry entry({
    double hours = 1.0,
    String description = 'test',
    String date = '2026-11-24',
  }) => TimesheetEntry(
    id: 5,
    taskName: '',
    projectName: 'Field Service',
    description: description,
    hours: hours,
    date: date,
    taskId: 0,
    projectId: 15,
  );

  Future<void> openEditing(WidgetTester tester, TimesheetEntry e) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => TimesheetDetailScreen.push(context, e),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Menu -> Edit.
    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Timesheet'), findsOneWidget);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
    await tester.pumpAndSettle();
  }

  // What each of these has in common: the form shows the value differently
  // from how it is stored, so comparing with the stored entry saw an edit.
  final untouched = <String, TimesheetEntry>{
    'a timer entry (1h 7m 23s)': entry(hours: 1.1231),
    'a duration that is not a whole number of minutes': entry(hours: 1 / 3),
    'a note with trailing spaces': entry(description: 'test  \n'),
    'an entry with no usable date': entry(date: ''),
    'a plain entry': entry(),
  };

  for (final c in untouched.entries) {
    testWidgets('back without editing just leaves: ${c.key}', (tester) async {
      await openEditing(tester, c.value);

      await back(tester);

      expect(find.text('Discard Changes?'), findsNothing);
      expect(find.text('Edit Timesheet'), findsNothing);
    });
  }

  testWidgets('a real edit still asks before discarding it', (tester) async {
    await openEditing(tester, entry(hours: 1.1231));
    await tester.enterText(find.widgetWithText(TextField, 'test'), 'test 2');
    await tester.pump();

    await back(tester);

    expect(find.text('Discard Changes?'), findsOneWidget);
    expect(find.text('Edit Timesheet'), findsOneWidget);
  });
}
