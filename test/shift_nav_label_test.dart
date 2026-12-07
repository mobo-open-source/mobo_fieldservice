import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/fsm_gateway.dart';
import 'package:mobo_feild_service/shared/widgets/navigation/app_bottom_nav.dart';

/// On Odoo 20 a visit is a shift, so the Task tab reads "Shift" there;
/// Odoo 17-19 keep "Task".
void main() {
  tearDown(() => FsmGateway.planningNotifier.value = false);

  test('only the Task tab is renamed, and only on Odoo 20', () {
    expect(AppBottomNav.labelFor(1, planning: false), 'Task');
    expect(AppBottomNav.labelFor(1, planning: true), 'Shift');
    for (final i in [0, 2, 3, 4]) {
      expect(
        AppBottomNav.labelFor(i, planning: true),
        AppBottomNav.labelFor(i, planning: false),
      );
    }
  });

  testWidgets('the bottom nav follows the Odoo 20 detection', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppBottomNav(
            currentIndex: 1,
            onTabSelected: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Task'), findsOneWidget);
    expect(find.text('Shift'), findsNothing);

    // Detection finishes after the bar was built.
    FsmGateway.planningNotifier.value = true;
    await tester.pump();
    expect(find.text('Shift'), findsOneWidget);
    expect(find.text('Task'), findsNothing);
  });

  test('logout / account switch forgets Odoo 20', () {
    FsmGateway.planningNotifier.value = true;
    FsmGateway.reset();
    expect(FsmGateway.planningNotifier.value, isFalse);
    expect(FsmGateway.isPlanningCached, isFalse);
  });
}
