/// What the user sees on the Task tab: the Odoo-style board, the Kanban/List
/// switcher, and the status row that hosts it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/features/tasks/model/task_filter.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';
import 'package:mobo_feild_service/features/tasks/model/task_view_mode.dart';
import 'package:mobo_feild_service/features/tasks/provider/task_provider.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';
import 'package:mobo_feild_service/features/tasks/widgets/kanban/task_kanban_board.dart';
import 'package:mobo_feild_service/features/tasks/widgets/kanban/task_kanban_card.dart';
import 'package:mobo_feild_service/features/tasks/widgets/kanban/task_kanban_shimmer.dart';
import 'package:mobo_feild_service/features/tasks/widgets/task_card.dart';
import 'package:mobo_feild_service/features/tasks/widgets/task_list_body.dart';
import 'package:mobo_feild_service/features/tasks/widgets/task_view_selector.dart';
import 'package:mobo_feild_service/shared/widgets/avatars/profile_avatar.dart';
import 'package:mobo_feild_service/shared/widgets/filters/filter_status_row.dart';
import 'package:mocktail/mocktail.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockTaskService extends Mock implements TaskService {}

const _fsm = (warrantyEnabled: false, worksheetEnabled: false);

TaskModel task(
  int id, {
  DateTime? start,
  DateTime? end,
  String name = 'Task',
  String stage = 'New',
  String partner = '',
  String city = '',
  String tags = '',
  String assignee = '',
  int priority = 0,
  double hours = 0,
  List<int> ids = const [],
}) => TaskModel(
  id: id,
  name: '$name $id',
  projectName: 'Field Service',
  stageName: stage,
  assigneeName: assignee,
  createDate: '2026-01-01',
  partnerName: partner,
  partnerStreet: '',
  partnerCity: city,
  partnerCountry: '',
  partnerPhone: '',
  scheduledStart: '',
  scheduledEnd: '',
  deadline: '',
  priority: priority,
  description: '',
  allocatedHours: hours,
  effectiveHours: 0,
  remainingHours: 0,
  tagNames: tags,
  underWarranty: false,
  plannedDateBegin: start,
  plannedDateEnd: end,
  assigneeIds: ids,
);

/// The Odoo screenshot's data: three unscheduled tasks, one finished on
/// 06 Nov, two ABC visits on 20 Nov.
List<TaskModel> screenshotTasks() => [
  task(1, name: 'test', partner: 'Abigail Peterson'),
  task(2, name: 'nihal', partner: 'Acme Corporation', city: 'Pleasant Hill'),
  task(3, name: 'uds', partner: 'Acme Corporation', city: 'Pleasant Hill'),
  task(
    4,
    name: 'Testing',
    stage: 'Done',
    partner: 'Acme Corporation',
    city: 'Pleasant Hill',
    tags: 'Architecture, External, Finance',
    priority: 3,
    start: DateTime(2026, 11, 6, 16, 5),
    end: DateTime(2026, 11, 7, 16, 5),
  ),
  task(
    5,
    name: 'ABC',
    partner: 'Azure Interior',
    city: 'Fremont',
    tags: 'Architecture, Construction, Design',
    hours: 48.48,
    assignee: 'Mitchell Admin',
    start: DateTime(2026, 11, 20, 16),
    end: DateTime(2026, 11, 30, 17),
  ),
  task(
    6,
    name: 'ABC',
    partner: 'Azure Interior',
    city: 'Fremont',
    tags: 'Architecture, Construction, Design',
    hours: 48.50,
    assignee: 'Mitchell Admin',
    start: DateTime(2026, 11, 20, 16),
    end: DateTime(2026, 11, 30, 17),
  ),
];

void main() {
  late MockTaskService service;

  setUpAll(() => registerFallbackValue(<int>[]));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = MockTaskService();
    when(() => service.fetchFsmSettings()).thenAnswer((_) async => _fsm);
    when(
      () => service.fetchTasksPaged(
        search: any(named: 'search'),
        stageFilter: any(named: 'stageFilter'),
        filters: any(named: 'filters'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
        includeWarranty: any(named: 'includeWarranty'),
        includeWorksheet: any(named: 'includeWorksheet'),
        order: any(named: 'order'),
      ),
    ).thenAnswer(
      (_) async => TaskPageResult(
        tasks: screenshotTasks(),
        total: screenshotTasks().length,
      ),
    );
  });

  Future<TaskProvider> loaded({
    TaskViewMode mode = TaskViewMode.kanban,
    TaskPageResult? result,
  }) async {
    if (result != null) {
      when(
        () => service.fetchTasksPaged(
          search: any(named: 'search'),
          stageFilter: any(named: 'stageFilter'),
          filters: any(named: 'filters'),
          offset: any(named: 'offset'),
          limit: any(named: 'limit'),
          includeWarranty: any(named: 'includeWarranty'),
          includeWorksheet: any(named: 'includeWorksheet'),
          order: any(named: 'order'),
        ),
      ).thenAnswer((_) async => result);
    }
    final p = TaskProvider(service: service, initialViewMode: mode);
    addTearDown(p.dispose);
    await p.fetchTasks();
    return p;
  }

  Widget host(Widget child, TaskProvider p, {ThemeMode theme = ThemeMode.light}) =>
      MultiProvider(
        providers: [
          ChangeNotifierProvider<TaskProvider>.value(value: p),
          ChangeNotifierProvider<TimesheetProvider>(
            create: (_) => TimesheetProvider(),
          ),
        ],
        child: MaterialApp(
          themeMode: theme,
          darkTheme: ThemeData.dark(),
          home: Scaffold(body: child),
        ),
      );

  Finder header(String label) =>
      find.textContaining(label, findRichText: true);

  group('the board matches the Odoo backend', () {
    testWidgets('None, then each day, with a count in every header',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final p = await loaded();
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(header('None  3'), findsOneWidget);
      expect(header('06 Nov 2026  1'), findsOneWidget);
      expect(header('20 Nov 2026  2'), findsOneWidget);

      // ...left to right in that order.
      final none = tester.getTopLeft(header('None  3')).dx;
      final nov6 = tester.getTopLeft(header('06 Nov 2026')).dx;
      final nov20 = tester.getTopLeft(header('20 Nov 2026')).dx;
      expect(none, lessThan(nov6));
      expect(nov6, lessThan(nov20));
    });

    testWidgets('a card carries what the backend card does', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final p = await loaded();
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(find.text('Azure Interior • Fremont'), findsNWidgets(2));
      expect(find.text('Architecture'), findsWidgets);
      expect(find.text('Construction'), findsNWidgets(2));
      expect(find.text('Nov 20, 4:00 PM  →  Nov 30, 5:00 PM'), findsNWidgets(2));
      expect(find.text('48.48'), findsOneWidget);
      // Assignee initials, as an avatar.
      expect(find.text('MA'), findsNWidgets(2));
      // Stage badge on a date board (the column doesn't say it).
      expect(find.text('Done'), findsOneWidget);
      // The finished card has its tick.
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('long tag lists fold into a +N chip', (tester) async {
      final p = await loaded(
        result: TaskPageResult(
          tasks: [task(1, tags: 'A, B, C, D, E', start: DateTime(2026, 11, 20))],
          total: 1,
        ),
      );
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(find.text('A'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('D'), findsNothing);
      expect(find.text('+2'), findsOneWidget);
    });

    testWidgets('more than three assignees fold into a +N avatar',
        (tester) async {
      final p = await loaded(
        result: TaskPageResult(
          tasks: [
            task(1, assignee: 'Ann Lee, Bo Chen, Cy Dun, Di Eng, Ed Fox'),
          ],
          total: 1,
        ),
      );
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(find.text('AL'), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
    });

    testWidgets('narrow phones get columns that fit, not clipped ones',
        (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final p = await loaded();
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(tester.takeException(), isNull);
      final width = tester.getSize(header('None  3').first).width;
      expect(width, lessThan(320));
    });

    testWidgets('dark theme renders', (tester) async {
      final p = await loaded();
      await tester.pumpWidget(
        host(TaskKanbanBoard(isDark: true), p, theme: ThemeMode.dark),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(header('20 Nov 2026'), findsOneWidget);
    });

    testWidgets('says so when the board could not load every task',
        (tester) async {
      final p = await loaded(
        result: TaskPageResult(
          tasks: [task(1), task(2)],
          total: 1200,
        ),
      );
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(
        find.textContaining('Showing 2 of 1200 tasks'),
        findsOneWidget,
      );
    });

    testWidgets('no note when everything fit', (tester) async {
      final p = await loaded();
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();
      expect(find.textContaining('Showing'), findsNothing);
    });
  });

  group('Group by re-cuts the board', () {
    testWidgets('by stage: stage columns in sequence, no redundant badge',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final p = await loaded(
        result: TaskPageResult(
          tasks: [
            task(1, stage: 'Done'),
            task(2, stage: 'New'),
            task(3, stage: 'New'),
          ],
          total: 3,
        ),
      );
      p.setGroupBy(TaskGroupBy.stage);
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();

      expect(header('New  2'), findsOneWidget);
      expect(header('Done  1'), findsOneWidget);
      // The stage is the column now, so the card doesn't repeat it.
      expect(find.text('New'), findsNothing);
      expect(find.text('Done'), findsNothing);
    });
  });

  group('TaskListBody picks the view', () {
    testWidgets('Kanban mode shows the board, not the list', (tester) async {
      final p = await loaded(mode: TaskViewMode.kanban);
      await tester.pumpWidget(host(const TaskListBody(), p));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(TaskKanbanBoard), findsOneWidget);
      expect(find.byType(TaskCard), findsNothing);
    });

    testWidgets('List mode shows the list, not the board', (tester) async {
      final p = await loaded(mode: TaskViewMode.list);
      await tester.pumpWidget(host(const TaskListBody(), p));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(TaskKanbanBoard), findsNothing);
      expect(find.byType(TaskCard), findsWidgets);
    });

    testWidgets('the board loads behind a board-shaped skeleton',
        (tester) async {
      // Hold the request open so the loading state is what's on screen.
      final gate = Completer<TaskPageResult>();
      when(
        () => service.fetchTasksPaged(
          search: any(named: 'search'),
          stageFilter: any(named: 'stageFilter'),
          filters: any(named: 'filters'),
          offset: any(named: 'offset'),
          limit: any(named: 'limit'),
          includeWarranty: any(named: 'includeWarranty'),
          includeWorksheet: any(named: 'includeWorksheet'),
          order: any(named: 'order'),
        ),
      ).thenAnswer((_) => gate.future);

      final p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      addTearDown(p.dispose);
      final loading = p.fetchTasks();
      await tester.pumpWidget(host(const TaskListBody(), p));
      await tester.pump();

      expect(p.isLoading, isTrue);
      expect(find.byType(TaskKanbanShimmer), findsOneWidget);
      expect(find.byType(TaskKanbanBoard), findsNothing);

      gate.complete(
        TaskPageResult(tasks: screenshotTasks(), total: 6),
      );
      await loading;
      // The switcher cross-fades: one frame to finish the fade, one more to
      // drop the outgoing skeleton.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(TaskKanbanBoard), findsOneWidget);
      expect(find.byType(TaskKanbanShimmer), findsNothing);
    });

    testWidgets('no tasks gives the usual empty state in either view',
        (tester) async {
      final p = await loaded(
        result: const TaskPageResult(tasks: [], total: 0),
      );
      await tester.pumpWidget(host(const TaskListBody(), p));
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('No Tasks Found'), findsOneWidget);
      expect(find.byType(TaskKanbanBoard), findsNothing);
    });
  });

  group('TaskKanbanCard helpers', () {
    test('partner line joins customer and city, skipping blanks', () {
      expect(
        TaskKanbanCard.partnerLine(task(1, partner: 'Azure', city: 'Fremont')),
        'Azure • Fremont',
      );
      expect(TaskKanbanCard.partnerLine(task(1, partner: 'Azure')), 'Azure');
      expect(TaskKanbanCard.partnerLine(task(1)), '');
    });

    test('schedule shows whichever ends exist', () {
      expect(TaskKanbanCard.scheduleText(task(1)), '');
      expect(
        TaskKanbanCard.scheduleText(
          task(1, start: DateTime(2026, 11, 20, 16)),
        ),
        'Nov 20, 4:00 PM',
      );
      expect(
        TaskKanbanCard.scheduleText(
          task(
            1,
            start: DateTime(2026, 11, 20, 16),
            end: DateTime(2026, 11, 30, 17),
          ),
        ),
        'Nov 20, 4:00 PM  →  Nov 30, 5:00 PM',
      );
    });
  });

  group('assignee photos on the card', () {
    // A real 1x1 PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );

    Future<TaskProvider> boardWith(
      List<TaskModel> tasks,
      Map<int, Uint8List> photos,
    ) async {
      when(() => service.fetchUserAvatars(any()))
          .thenAnswer((_) async => photos);
      return loaded(
        result: TaskPageResult(tasks: tasks, total: tasks.length),
      );
    }

    Future<void> show(WidgetTester tester, TaskProvider p) async {
      await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('shows the profile photo instead of initials', (tester) async {
      final p = await boardWith(
        [task(1, assignee: 'Ann Lee', ids: [7])],
        {7: png},
      );
      await show(tester, p);

      expect(find.byType(ProfileAvatar), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('AL'), findsNothing);
    });

    testWidgets('falls back to initials when there is no photo',
        (tester) async {
      final p = await boardWith(
        [task(1, assignee: 'Ann Lee', ids: [7])],
        {},
      );
      await show(tester, p);

      expect(find.byType(ProfileAvatar), findsNothing);
      expect(find.text('AL'), findsOneWidget);
    });

    testWidgets('mixes photos and initials on one card', (tester) async {
      final p = await boardWith(
        [task(1, assignee: 'Ann Lee, Bo Chen', ids: [7, 9])],
        {7: png},
      );
      await show(tester, p);

      expect(find.byType(ProfileAvatar), findsOneWidget);
      expect(find.text('AL'), findsNothing);
      expect(find.text('BC'), findsOneWidget);
    });

    testWidgets('never puts a photo on a name it cannot be sure of',
        (tester) async {
      // 2 ids but only 1 resolved name: whose photo is whose is unknowable.
      final p = await boardWith(
        [task(1, assignee: 'Bo Chen', ids: [7, 9])],
        {7: png, 9: png},
      );
      await show(tester, p);

      expect(find.byType(ProfileAvatar), findsNothing);
      expect(find.text('BC'), findsOneWidget);
    });

    testWidgets('shows photos even when the names did not resolve',
        (tester) async {
      final p = await boardWith([task(1, ids: [7])], {7: png});
      await show(tester, p);
      expect(find.byType(ProfileAvatar), findsOneWidget);
    });

    testWidgets('initials swap to the photo when it arrives, without a reload',
        (tester) async {
      final gate = Completer<Map<int, Uint8List>>();
      when(() => service.fetchUserAvatars(any()))
          .thenAnswer((_) => gate.future);
      final p = await loaded(
        result: TaskPageResult(
          tasks: [task(1, assignee: 'Ann Lee', ids: [7])],
          total: 1,
        ),
      );
      await show(tester, p);
      expect(find.text('AL'), findsOneWidget);
      expect(find.byType(ProfileAvatar), findsNothing);

      gate.complete({7: png});
      await tester.pump();
      await tester.pump();

      expect(find.byType(ProfileAvatar), findsOneWidget);
      expect(find.text('AL'), findsNothing);
    });

    testWidgets('a photo that cannot be decoded falls back to initials',
        (tester) async {
      final p = await boardWith(
        [task(1, assignee: 'Ann Lee', ids: [7])],
        {7: Uint8List.fromList([1, 2, 3])}, // not an image
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(host(TaskKanbanBoard(isDark: false), p));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      await tester.pump();

      expect(find.text('AL'), findsOneWidget);
    });
  });

  group('TaskViewSelector', () {
    Widget selector(
      TaskViewMode mode,
      ValueChanged<TaskViewMode> onChanged,
    ) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: TaskViewSelector(
            mode: mode,
            onChanged: onChanged,
            isDark: false,
          ),
        ),
      ),
    );

    testWidgets('shows the current view with the CRM\'s icon', (tester) async {
      await tester.pumpWidget(selector(TaskViewMode.kanban, (_) {}));
      expect(find.text('Kanban'), findsOneWidget);
      expect(find.byIcon(Icons.view_kanban), findsOneWidget);

      await tester.pumpWidget(selector(TaskViewMode.list, (_) {}));
      expect(find.text('List'), findsOneWidget);
      expect(find.byIcon(Icons.menu), findsOneWidget);
    });

    testWidgets('opens a menu of both views and reports the choice',
        (tester) async {
      TaskViewMode? picked;
      await tester.pumpWidget(selector(TaskViewMode.kanban, (m) => picked = m));

      await tester.tap(find.byType(TaskViewSelector));
      await tester.pumpAndSettle();
      expect(find.text('List'), findsOneWidget);
      expect(find.text('Kanban'), findsNWidgets(2)); // button + menu item

      await tester.tap(find.text('List'));
      await tester.pumpAndSettle();
      expect(picked, TaskViewMode.list);
    });

    /// The colour of the popup's own surface (the nearest Material behind
    /// the "List" entry).
    Color? menuSurface(WidgetTester tester) => tester
        .widgetList<Material>(
          find.ancestor(of: find.text('List'), matching: find.byType(Material)),
        )
        .map((m) => m.color)
        .firstWhere((c) => c != null && c.a > 0, orElse: () => null);

    testWidgets(
      'the menu is white, not the brand-tinted surface Material 3 would pick',
      (tester) async {
        // The app's own theme seeds its colour scheme from the pink brand
        // colour, which tints the default popup surface pink.
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              colorScheme: ColorScheme.fromSeed(
                seedColor: const Color(0xFFC03355),
              ),
            ),
            home: Scaffold(
              body: Center(
                child: TaskViewSelector(
                  mode: TaskViewMode.kanban,
                  onChanged: (_) {},
                  isDark: false,
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.byType(TaskViewSelector));
        await tester.pumpAndSettle();

        expect(menuSurface(tester), Colors.white);
      },
    );

    testWidgets('and the dark popup colour in dark mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: Brightness.dark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFFC03355),
              brightness: Brightness.dark,
            ),
          ),
          home: Scaffold(
            body: Center(
              child: TaskViewSelector(
                mode: TaskViewMode.kanban,
                onChanged: (_) {},
                isDark: true,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TaskViewSelector));
      await tester.pumpAndSettle();

      expect(menuSurface(tester), const Color(0xFF2C2C2C));
    });

    testWidgets('choosing the view already showing reports nothing',
        (tester) async {
      var calls = 0;
      await tester.pumpWidget(selector(TaskViewMode.kanban, (_) => calls++));

      await tester.tap(find.byType(TaskViewSelector));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kanban').last);
      await tester.pumpAndSettle();
      expect(calls, 0);
    });
  });

  group('FilterStatusRow with the selector', () {
    Widget row({
      required Size size,
      int filters = 0,
      String? groupBy,
      bool hasRecords = true,
      bool multiplePages = false,
      Widget? viewSelector,
    }) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(
          body: FilterStatusRow(
            filterCount: filters,
            groupByLabel: groupBy,
            isDark: false,
            paginationText: '1–13 / 13',
            canPrev: false,
            canNext: multiplePages,
            onPrev: () {},
            onNext: () {},
            hasMultiplePages: multiplePages,
            hasRecords: hasRecords,
            viewSelector: viewSelector,
          ),
        ),
      ),
    );

    Widget sel() => TaskViewSelector(
      mode: TaskViewMode.kanban,
      onChanged: (_) {},
      isDark: false,
    );

    testWidgets('does not overflow on a 320px phone with everything showing',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        row(
          size: const Size(320, 640),
          filters: 3,
          groupBy: 'Assignee',
          multiplePages: true,
          viewSelector: sel(),
        ),
      );
      expect(tester.takeException(), isNull);
      // Icon-only at this width (the label would not fit beside the rest).
      expect(find.byIcon(Icons.view_kanban), findsOneWidget);
      expect(find.text('Kanban'), findsNothing);
      expect(find.text('1–13 / 13'), findsOneWidget);
    });

    testWidgets('keeps its label from 360px up, still without overflow',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        row(
          size: const Size(360, 640),
          filters: 3,
          groupBy: 'Assignee',
          multiplePages: true,
          viewSelector: sel(),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Kanban'), findsOneWidget);
    });

    testWidgets('the selector stays when there are no records to count',
        (tester) async {
      await tester.pumpWidget(
        row(size: const Size(400, 700), hasRecords: false, viewSelector: sel()),
      );
      expect(find.text('Kanban'), findsOneWidget);
      expect(find.text('1–13 / 13'), findsNothing);
    });

    testWidgets('without a selector the row is what it was', (tester) async {
      await tester.pumpWidget(row(size: const Size(400, 700)));
      expect(find.text('No filters applied'), findsOneWidget);
      expect(find.byType(TaskViewSelector), findsNothing);
      expect(find.text('1–13 / 13'), findsOneWidget);
    });

    testWidgets('filter badges still show beside the selector',
        (tester) async {
      await tester.pumpWidget(
        row(
          size: const Size(400, 700),
          filters: 2,
          groupBy: 'Status',
          viewSelector: sel(),
        ),
      );
      expect(find.text('2'), findsOneWidget);
      expect(find.text('active'), findsOneWidget);
      expect(find.text('Status'), findsOneWidget);
    });
  });
}
