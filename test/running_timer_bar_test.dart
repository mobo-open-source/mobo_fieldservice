import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/model/project_item_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/shared/widgets/timer/running_timer_bar.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the strip shows only while a timer exists and opens its task',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final provider = TimesheetProvider();
    int? opened;

    await tester.pumpWidget(
      ChangeNotifierProvider<TimesheetProvider>.value(
        value: provider,
        child: MaterialApp(
          home: Scaffold(
            bottomNavigationBar: RunningTimerBar(onOpen: (id) => opened = id),
          ),
        ),
      ),
    );
    expect(find.byType(InkWell), findsNothing);

    provider.startGlobalTimer(
      ProjectItem(id: 7, name: 'Fix wiring', projectName: 'Electrician', stageName: ''),
      99,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Fix wiring'), findsOneWidget);

    tester.widget<InkWell>(find.byType(InkWell)).onTap!();
    expect(opened, 7);

    provider.clearGlobalTimer();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Fix wiring'), findsNothing);
  });
}
