/// Background refresh of the Dashboard: task counts, the task cards and the
/// check-in card must follow changes made in Odoo when the user comes back,
/// without a shimmer, and a failed refresh must never blank what is showing.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/dashboard/model/dashboard_task_model.dart';
import 'package:mobo_feild_service/features/dashboard/model/task_stats_model.dart';
import 'package:mobo_feild_service/features/dashboard/provider/check_in_provider.dart';
import 'package:mobo_feild_service/features/dashboard/provider/dashboard_task_provider.dart';
import 'package:mobo_feild_service/features/dashboard/provider/task_stats_provider.dart';
import 'package:mobo_feild_service/features/dashboard/services/check_in_service.dart';
import 'package:mobo_feild_service/features/dashboard/services/dashboard_task_service.dart';
import 'package:mobo_feild_service/features/dashboard/services/task_stats_service.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';
import 'package:mocktail/mocktail.dart';

class MockTaskStatsService extends Mock implements TaskStatsService {}

class MockDashboardTaskService extends Mock implements DashboardTaskService {}

class MockTaskService extends Mock implements TaskService {}

class MockCheckInService extends Mock implements CheckInService {}

const _stats = TaskStats(
  activeTasks: 3,
  assignedTasks: 5,
  completedTasks: 2,
  totalTasks: 10,
);

DashboardTask task(int id, {String name = 'Task', String stage = 'New'}) =>
    DashboardTask(
      id: id,
      name: '$name $id',
      projectName: 'Field Service',
      stageName: stage,
      assigneeName: 'Alice',
      partnerName: 'Client',
      partnerAddress: '1 Main St',
      deadline: '2030-12-31',
      scheduledStart: '',
      scheduledEnd: '',
      priority: 0,
      partnerLat: 0,
      partnerLng: 0,
    );

const _fsm = (warrantyEnabled: false, worksheetEnabled: false);

void main() {
  group('TaskStatsProvider.refreshIfStale', () {
    late MockTaskStatsService service;
    late TaskStatsProvider provider;

    setUp(() {
      service = MockTaskStatsService();
      provider = TaskStatsProvider(service: service);
    });
    tearDown(() => provider.dispose());

    test('does nothing before the first load', () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.refreshIfStale(maxAge: Duration.zero);
      verifyNever(() => service.fetchTaskStats());
    });

    test('is debounced right after a load', () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.fetch();
      await provider.refreshIfStale();
      verify(() => service.fetchTaskStats()).called(1);
    });

    test('picks up new counts without the refresh shimmer', () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.fetch();

      const more = TaskStats(
        activeTasks: 4,
        assignedTasks: 6,
        completedTasks: 2,
        totalTasks: 11,
      );
      when(() => service.fetchTaskStats()).thenAnswer((_) async => more);
      final refreshing = <bool>[];
      provider.addListener(() => refreshing.add(provider.isRefreshing));
      await provider.refreshIfStale(maxAge: Duration.zero);

      expect(provider.stats, more);
      // isRefreshing is what makes the grid swap to its shimmer.
      expect(refreshing, isNotEmpty);
      expect(refreshing, everyElement(isFalse));
    });

    test('identical counts do not rebuild', () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.fetch();
      var notified = 0;
      provider.addListener(() => notified++);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(notified, 0);
    });

    test('a failed refresh keeps the counts and raises no error', () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.fetch();
      when(() => service.fetchTaskStats()).thenThrow(Exception('502'));
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.stats, _stats);
      expect(provider.error, isNull);
    });

    test('a result for the previous company is dropped after reset()',
        () async {
      when(() => service.fetchTaskStats()).thenAnswer((_) async => _stats);
      await provider.fetch();

      final gate = Completer<TaskStats>();
      when(() => service.fetchTaskStats()).thenAnswer((_) => gate.future);
      final inFlight = provider.refreshIfStale(maxAge: Duration.zero);
      provider.reset();
      gate.complete(const TaskStats(
        activeTasks: 99,
        assignedTasks: 99,
        completedTasks: 99,
        totalTasks: 99,
      ));
      await inFlight;

      expect(provider.stats, const TaskStats.empty());
      expect(provider.isInitialized, isFalse);
    });
  });

  group('DashboardTaskProvider.refreshIfStale', () {
    late MockDashboardTaskService service;
    late MockTaskService taskService;
    late DashboardTaskProvider provider;

    setUp(() {
      service = MockDashboardTaskService();
      taskService = MockTaskService();
      when(() => taskService.fetchFsmSettings()).thenAnswer((_) async => _fsm);
      provider = DashboardTaskProvider(
        service: service,
        taskService: taskService,
      );
    });
    tearDown(() => provider.dispose());

    test('updates the visible tab in place, without the shimmer', () async {
      when(() => service.fetchByTab('New')).thenAnswer((_) async => [task(1)]);
      await provider.init();

      when(() => service.fetchByTab('New'))
          .thenAnswer((_) async => [task(2), task(1)]);
      final loading = <bool>[];
      provider.addListener(() => loading.add(provider.isLoading));
      await provider.refreshIfStale(maxAge: Duration.zero);

      expect(provider.tasks.map((t) => t.id), [2, 1]);
      expect(loading, isNotEmpty);
      expect(loading, everyElement(isFalse));
    });

    test('unchanged data does not rebuild', () async {
      when(() => service.fetchByTab('New')).thenAnswer((_) async => [task(1)]);
      await provider.init();
      var notified = 0;
      provider.addListener(() => notified++);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(notified, 0);
    });

    test('a failed refresh keeps the list', () async {
      when(() => service.fetchByTab('New')).thenAnswer((_) async => [task(1)]);
      await provider.init();
      when(() => service.fetchByTab('New')).thenThrow(Exception('502'));
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.tasks.map((t) => t.id), [1]);
      expect(provider.error, isNull);
    });

    test('keeps the user\'s "Show more" state', () async {
      when(() => service.fetchByTab('New'))
          .thenAnswer((_) async => [for (var i = 1; i <= 12; i++) task(i)]);
      await provider.init();
      provider.loadMore(0);
      expect(provider.getVisibleCount(0), 10);

      when(() => service.fetchByTab('New'))
          .thenAnswer((_) async => [for (var i = 1; i <= 13; i++) task(i)]);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.getVisibleCount(0), 10);
    });

    test('drops other sub-tabs\' stale lists so they reload when selected',
        () async {
      when(() => service.fetchByTab(any()))
          .thenAnswer((_) async => [task(1)]);
      await provider.init();
      await provider.selectTab(2); // In Progress, cached
      await provider.selectTab(0); // back to New
      clearInteractions(service);

      when(() => service.fetchByTab(any()))
          .thenAnswer((_) async => [task(1), task(2)]);
      await provider.refreshIfStale(maxAge: Duration.zero);
      clearInteractions(service);

      await provider.selectTab(2);
      verify(() => service.fetchByTab('In Progress')).called(1);
    });

    test('never fetches Nearby in the background (GPS / permission prompt)',
        () async {
      when(() => service.fetchByTab(any())).thenAnswer((_) async => [task(1)]);
      await provider.init();
      await provider.selectTab(1); // Nearby
      clearInteractions(service);

      await provider.refreshIfStale(maxAge: Duration.zero);
      verifyNever(() => service.fetchByTab(any()));
    });

    test('retries a first load that failed', () async {
      when(() => service.fetchByTab('New')).thenThrow(Exception('502'));
      await provider.init();
      expect(provider.error, isNotNull);

      when(() => service.fetchByTab('New')).thenAnswer((_) async => [task(1)]);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.tasks.map((t) => t.id), [1]);
      expect(provider.error, isNull);
    });

    test('an explicit pull-to-refresh supersedes an in-flight background one',
        () async {
      when(() => service.fetchByTab('New')).thenAnswer((_) async => [task(1)]);
      await provider.init();

      final slow = Completer<List<DashboardTask>>();
      when(() => service.fetchByTab('New')).thenAnswer((_) => slow.future);
      final background = provider.refreshIfStale(maxAge: Duration.zero);

      when(() => service.fetchByTab('New'))
          .thenAnswer((_) async => [task(5)]);
      await provider.refresh();
      slow.complete([task(99)]); // older snapshot lands last
      await background;

      expect(provider.tasks.map((t) => t.id), [5]);
    });
  });

  group('CheckInProvider.refreshIfStale', () {
    late MockCheckInService service;
    late CheckInProvider provider;

    AttendanceStatus checkedIn() => AttendanceStatus(
      isCheckedIn: true,
      checkInTime: DateTime(2026, 11, 9, 9),
      attendanceId: 7,
    );
    const checkedOut = AttendanceStatus(isCheckedIn: false);

    setUp(() {
      service = MockCheckInService();
      when(() => service.isAttendanceInstalled()).thenAnswer((_) async => true);
      when(() => service.fetchCurrentStatus())
          .thenAnswer((_) async => checkedOut);
      provider = CheckInProvider(service: service);
    });
    tearDown(() => provider.dispose());

    test('does nothing before the first load', () async {
      await provider.refreshIfStale(maxAge: Duration.zero);
      verifyNever(() => service.fetchCurrentStatus());
    });

    test('a first load that failed is tried again', () async {
      var calls = 0;
      when(() => service.fetchCurrentStatus()).thenAnswer((_) async {
        if (++calls == 1) throw Exception('Session Expired');
        return checkedIn();
      });
      await provider.init();
      expect(provider.isCheckedIn, isFalse);

      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.isCheckedIn, isTrue);
      expect(calls, 2);
    });

    test('shows a check-in made in Odoo, without the shimmer', () async {
      await provider.init();
      expect(provider.isCheckedIn, isFalse);

      when(() => service.fetchCurrentStatus())
          .thenAnswer((_) async => checkedIn());
      final flags = <bool>[];
      provider.addListener(
        () => flags.add(provider.isRefreshing || provider.isInitializing),
      );
      await provider.refreshIfStale(maxAge: Duration.zero);

      expect(provider.isCheckedIn, isTrue);
      expect(provider.formattedCheckInTime, '9:00 AM');
      expect(flags, isNotEmpty);
      expect(flags, everyElement(isFalse));
    });

    test('shows a check-out made in Odoo', () async {
      when(() => service.fetchCurrentStatus())
          .thenAnswer((_) async => checkedIn());
      await provider.init();
      expect(provider.isCheckedIn, isTrue);

      when(() => service.fetchCurrentStatus())
          .thenAnswer((_) async => checkedOut);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.isCheckedIn, isFalse);
    });

    test('unchanged status does not rebuild', () async {
      await provider.init();
      var notified = 0;
      provider.addListener(() => notified++);
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(notified, 0);
    });

    test('a failed read leaves the card alone', () async {
      await provider.init();
      when(() => service.fetchCurrentStatus()).thenThrow(Exception('502'));
      await provider.refreshIfStale(maxAge: Duration.zero);
      expect(provider.isCheckedIn, isFalse);
      expect(provider.error, isNull);
    });

    test(
      'a slow background read can never overwrite the user\'s own check-in',
      () async {
        await provider.init(); // checked out

        // Background read starts first and is slow; it saw "checked out".
        final slow = Completer<AttendanceStatus>();
        when(() => service.fetchCurrentStatus()).thenAnswer((_) => slow.future);
        final background = provider.refreshIfStale(maxAge: Duration.zero);

        // The user taps Check in meanwhile.
        when(() => service.checkIn()).thenAnswer(
          (_) async => AttendanceStatus(
            isCheckedIn: true,
            checkInTime: DateTime(2026, 11, 9, 10),
            attendanceId: 8,
          ),
        );
        await provider.toggle();
        expect(provider.isCheckedIn, isTrue);

        // The old read finally lands, still saying "checked out".
        slow.complete(checkedOut);
        await background;

        expect(provider.isCheckedIn, isTrue);
      },
    );
  });
}
