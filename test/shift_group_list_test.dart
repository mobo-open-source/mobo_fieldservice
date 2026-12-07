import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/features/shifts/model/shift_model.dart';
import 'package:mobo_feild_service/features/shifts/pages/shift_list_screen.dart';
import 'package:mobo_feild_service/features/shifts/provider/shift_list_provider.dart';
import 'package:mobo_feild_service/features/shifts/services/shift_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Odoo 20 Shift list grouped: collapsible group cards with Expand All /
/// Collapse All, like the Timesheet list.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('grouped shifts collapse and expand like the Timesheet list',
      (tester) async {
    final p = ShiftListProvider(
      service: _PageService([
        const ShiftModel(
          id: 1,
          displayName: 'Boiler visit',
          state: ShiftState.scheduled,
          allocatedHours: 4,
        ),
        const ShiftModel(
          id: 2,
          displayName: 'Sink repair',
          state: ShiftState.draft,
          allocatedHours: 1.5,
        ),
        const ShiftModel(
          id: 3,
          displayName: 'Pipe check',
          state: ShiftState.scheduled,
          allocatedHours: 2,
        ),
      ]),
    );
    await p.applyFilters(
      mine: false,
      states: const {},
      groupBy: ShiftGroupBy.status,
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ShiftListProvider>.value(value: p),
          // The cards show a running timer.
          ChangeNotifierProvider<TimesheetProvider>(
            create: (_) => TimesheetProvider(),
          ),
        ],
        child: const MaterialApp(home: Scaffold(body: ShiftListScreen())),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 groups'), findsOneWidget);
    expect(find.text('Draft'), findsWidgets);
    expect(find.text('1 shift'), findsOneWidget);
    expect(find.text('2 shifts'), findsOneWidget);
    // Total allocated time per group.
    expect(find.text('6h'), findsOneWidget);
    expect(find.text('1h 30m'), findsOneWidget);
    expect(find.text('Collapse All'), findsOneWidget);
    expect(find.text('Expand All'), findsNothing);

    // A folded group's cards stay in the tree (the fold animates), but can't
    // be seen or tapped.
    Finder visible(String text) => find.text(text).hitTestable();

    // Tapping a group's header folds it away.
    await tester.tap(find.text('2 shifts'));
    await tester.pumpAndSettle();
    expect(visible('Boiler visit'), findsNothing);
    expect(visible('Sink repair'), findsOneWidget);
    expect(find.text('Expand All'), findsOneWidget);

    await tester.tap(find.text('Collapse All'));
    await tester.pumpAndSettle();
    expect(visible('Sink repair'), findsNothing);
    expect(find.text('Collapse All'), findsNothing);

    await tester.tap(find.text('Expand All'));
    await tester.pumpAndSettle();
    expect(visible('Boiler visit'), findsOneWidget);
    expect(visible('Sink repair'), findsOneWidget);
  });
}

class _PageService extends ShiftService {
  _PageService(this.rows);
  final List<ShiftModel> rows;

  @override
  Future<ShiftPage> fetchShifts({
    String search = '',
    Set<ShiftState> states = const {},
    bool mine = false,
    int offset = 0,
    int limit = 20,
    bool withTask = false,
    String sortBy = ShiftService.newestFirst,
  }) async =>
      ShiftPage(rows, rows.length);
}
