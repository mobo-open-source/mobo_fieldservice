/// The Task tab's Kanban / List switch at the provider level: the board asks
/// the server for the whole (capped) result in one go, the list keeps asking
/// for one page, and switching carries filters and search across.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/task_filter.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';
import 'package:mobo_feild_service/features/tasks/model/task_view_mode.dart';
import 'package:mobo_feild_service/features/tasks/provider/task_provider.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';
import 'package:mocktail/mocktail.dart';

class MockTaskService extends Mock implements TaskService {}

const _fsm = (warrantyEnabled: false, worksheetEnabled: false);

TaskModel task(int id, {List<int> ids = const []}) => TaskModel(
  id: id,
  name: 'Task $id',
  projectName: 'Field Service',
  stageName: 'New',
  assigneeName: 'Alice',
  createDate: '2026-01-01',
  partnerName: 'Client',
  partnerStreet: '',
  partnerCity: '',
  partnerCountry: '',
  partnerPhone: '',
  scheduledStart: '',
  scheduledEnd: '',
  deadline: '',
  priority: 0,
  description: '',
  allocatedHours: 0,
  effectiveHours: 0,
  remainingHours: 0,
  tagNames: '',
  underWarranty: false,
  assigneeIds: ids,
);

TaskPageResult page(List<TaskModel> t, {int? total}) =>
    TaskPageResult(tasks: t, total: total ?? t.length);

void main() {
  late MockTaskService service;

  setUpAll(() => registerFallbackValue(<int>[]));

  setUp(() {
    service = MockTaskService();
    when(() => service.fetchFsmSettings()).thenAnswer((_) async => _fsm);
  });

  When<Future<TaskPageResult>> fetch() => when(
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
  );

  VerificationResult verifyFetch({
    int? offset,
    int? limit,
    String? order,
  }) => verify(
    () => service.fetchTasksPaged(
      search: any(named: 'search'),
      stageFilter: any(named: 'stageFilter'),
      filters: any(named: 'filters'),
      // any() registers a matcher as a side effect, so it can't sit in a
      // `?? any()` -- hence the ternaries.
      // ignore: prefer_if_null_operators
      offset: offset == null ? any(named: 'offset') : offset,
      // ignore: prefer_if_null_operators
      limit: limit == null ? any(named: 'limit') : limit,
      includeWarranty: any(named: 'includeWarranty'),
      includeWorksheet: any(named: 'includeWorksheet'),
      // ignore: prefer_if_null_operators
      order: order == null ? any(named: 'order') : order,
    ),
  );

  group('opening view', () {
    test('the provider itself stays on the list, as it always was', () {
      expect(TaskProvider(service: service).viewMode, TaskViewMode.list);
    });

    test('the app opens on Kanban by passing it in', () {
      final p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      expect(p.viewMode, TaskViewMode.kanban);
      expect(p.isKanban, isTrue);
    });
  });

  group('the board loads everything at once', () {
    late TaskProvider p;
    setUp(() {
      p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      fetch().thenAnswer((_) async => page([task(1), task(2)]));
    });
    tearDown(() => p.dispose());

    test('asks for the whole capped result, from the start, by planned date',
        () async {
      await p.fetchTasks();
      verifyFetch(
        offset: 0,
        limit: TaskProvider.kanbanLimit,
        order: 'planned_date_begin desc, id desc',
      ).called(1);
    });

    test('is a single page: no arrows, one-page pagination', () async {
      fetch().thenAnswer((_) async => page([task(1), task(2)], total: 2));
      await p.fetchTasks();
      expect(p.totalPages, 1);
      expect(p.canGoNext, isFalse);
      expect(p.canGoPrev, isFalse);
    });

    test('the count pill reads "1–shown / total"', () async {
      fetch().thenAnswer((_) async => page([task(1), task(2)], total: 2));
      await p.fetchTasks();
      expect(p.paginationText, '1–2 / 2');
    });

    test('says so when the server has more than the board loaded', () async {
      fetch().thenAnswer((_) async => page([task(1), task(2)], total: 1200));
      await p.fetchTasks();
      expect(p.isBoardTruncated, isTrue);
      expect(p.paginationText, '1–2 / 1200');
    });

    test('is not truncated when everything fit', () async {
      await p.fetchTasks();
      expect(p.isBoardTruncated, isFalse);
    });

    test('never "steps back a page" -- the board has no pages', () async {
      fetch().thenAnswer((_) async => page(const [], total: 5));
      await p.fetchTasks();
      await pumpEventQueue();
      verifyFetch().called(1);
      expect(p.currentPage, 1);
    });
  });

  group('the list is unchanged', () {
    late TaskProvider p;
    setUp(() {
      p = TaskProvider(service: service);
      fetch().thenAnswer((_) async => page([task(1)], total: 45));
    });
    tearDown(() => p.dispose());

    test('still asks for one page of 20, the newest task first', () async {
      await p.fetchTasks();
      verifyFetch(offset: 0, limit: 20, order: 'id desc').called(1);
    });

    test('still pages, with arrows once there is more than a page', () async {
      await p.fetchTasks();
      expect(p.totalPages, 3);
      expect(p.canGoNext, isTrue);
      expect(p.paginationText, '1–20 / 45');
      await p.goToPage(2);
      verifyFetch(offset: 20, limit: 20).called(1);
    });

    test('is never "truncated" -- that only applies to the board', () async {
      await p.fetchTasks();
      expect(p.isBoardTruncated, isFalse);
    });
  });

  group('switching view', () {
    late TaskProvider p;
    setUp(() {
      p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      fetch().thenAnswer((_) async => page([task(1)], total: 45));
    });
    tearDown(() => p.dispose());

    test('reloads in the new mode (a page is not a board)', () async {
      await p.fetchTasks();
      clearInteractions(service);

      await p.setViewMode(TaskViewMode.list);

      expect(p.viewMode, TaskViewMode.list);
      verifyFetch(offset: 0, limit: 20, order: 'id desc').called(1);
    });

    test('and back to the board', () async {
      await p.setViewMode(TaskViewMode.list);
      clearInteractions(service);

      await p.setViewMode(TaskViewMode.kanban);

      verifyFetch(
        offset: 0,
        limit: TaskProvider.kanbanLimit,
        order: 'planned_date_begin desc, id desc',
      ).called(1);
    });

    test('choosing the view already showing does nothing', () async {
      await p.fetchTasks();
      clearInteractions(service);
      await p.setViewMode(TaskViewMode.kanban);
      verifyNever(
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
      );
    });

    test('shows the normal loading state while the other view loads',
        () async {
      await p.fetchTasks();
      final gate = Completer<TaskPageResult>();
      fetch().thenAnswer((_) => gate.future);

      final switching = p.setViewMode(TaskViewMode.list);
      expect(p.isLoading, isTrue);
      gate.complete(page([task(2)]));
      await switching;
      expect(p.isLoading, isFalse);
    });

    test('lands on page 1 and keeps filters, search and group-by', () async {
      await p.setFilters({TaskFilterBy.myTasks, TaskFilterBy.overdue});
      await p.setSearch('pump');
      p.setGroupBy(TaskGroupBy.stage);
      await p.setViewMode(TaskViewMode.list);
      await p.goToPage(2);

      await p.setViewMode(TaskViewMode.kanban);

      expect(p.currentPage, 1);
      expect(p.selectedFilters, {TaskFilterBy.myTasks, TaskFilterBy.overdue});
      expect(p.search, 'pump');
      expect(p.groupBy, TaskGroupBy.stage);
    });

    test('a failed load in the new view shows the error, with a retry', () async {
      await p.fetchTasks();
      fetch().thenThrow(Exception('502'));
      await p.setViewMode(TaskViewMode.list);
      expect(p.error, isNotNull);

      fetch().thenAnswer((_) async => page([task(3)]));
      await p.fetchTasks();
      expect(p.error, isNull);
      expect(p.tasks.map((t) => t.id), [3]);
    });

    test('the choice survives an account / company reset', () async {
      await p.setViewMode(TaskViewMode.list);
      p.reset();
      expect(p.viewMode, TaskViewMode.list);
    });
  });

  group('background refresh follows the view', () {
    test('a silent refresh on the board re-asks for the whole board',
        () async {
      final p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      addTearDown(p.dispose);
      fetch().thenAnswer((_) async => page([task(1)]));
      await p.fetchTasks();
      clearInteractions(service);

      fetch().thenAnswer((_) async => page([task(1), task(2)]));
      await p.refreshIfStale(maxAge: Duration.zero);

      verifyFetch(offset: 0, limit: TaskProvider.kanbanLimit).called(1);
      expect(p.tasks.map((t) => t.id), [1, 2]);
    });
  });

  group('assignee photos for the board', () {
    late TaskProvider p;
    final photo = Uint8List.fromList([1, 2, 3]);

    When<Future<Map<int, Uint8List>>> avatars() =>
        when(() => service.fetchUserAvatars(any()));

    setUp(() {
      p = TaskProvider(
        service: service,
        initialViewMode: TaskViewMode.kanban,
      );
      fetch().thenAnswer(
        (_) async => page([task(1, ids: [7, 9]), task(2, ids: [9, 11])]),
      );
      avatars().thenAnswer((_) async => {7: photo});
    });
    tearDown(() => p.dispose());

    test('looks up everyone assigned on the board in one request', () async {
      await p.fetchTasks();
      await pumpEventQueue();

      verify(() => service.fetchUserAvatars([7, 9, 11])).called(1);
      expect(p.avatarOf(7), photo);
    });

    test('a user without a photo just has none', () async {
      await p.fetchTasks();
      await pumpEventQueue();
      expect(p.avatarOf(9), isNull);
      expect(p.avatarOf(11), isNull);
    });

    test('tells listeners when the photos land', () async {
      final gate = Completer<Map<int, Uint8List>>();
      avatars().thenAnswer((_) => gate.future);
      await p.fetchTasks();

      var notified = 0;
      p.addListener(() => notified++);
      gate.complete({7: photo});
      await pumpEventQueue();

      expect(notified, 1);
      expect(p.avatarOf(7), photo);
    });

    test('the list does not pay for photos it never shows', () async {
      final list = TaskProvider(service: service);
      addTearDown(list.dispose);
      await list.fetchTasks();
      await pumpEventQueue();
      verifyNever(() => service.fetchUserAvatars(any()));
    });

    test('switching to the board fetches them', () async {
      final list = TaskProvider(service: service);
      addTearDown(list.dispose);
      await list.fetchTasks();
      await list.setViewMode(TaskViewMode.kanban);
      await pumpEventQueue();
      verify(() => service.fetchUserAvatars([7, 9, 11])).called(1);
    });

    test('does not ask again about users already looked up', () async {
      await p.fetchTasks();
      await pumpEventQueue();
      await p.fetchTasks();
      await pumpEventQueue();
      verify(() => service.fetchUserAvatars(any())).called(1);
    });

    test('only asks about the new people when the board changes', () async {
      await p.fetchTasks();
      await pumpEventQueue();
      clearInteractions(service);

      fetch().thenAnswer((_) async => page([task(1, ids: [7, 12])]));
      await p.fetchTasks();
      await pumpEventQueue();
      verify(() => service.fetchUserAvatars([12])).called(1);
    });

    test('asks again after a lookup that failed', () async {
      avatars().thenThrow(Exception('offline'));
      await p.fetchTasks();
      await pumpEventQueue();
      expect(p.avatarOf(7), isNull);
      expect(p.error, isNull); // never surfaced as a board error

      avatars().thenAnswer((_) async => {7: photo});
      await p.fetchTasks();
      await pumpEventQueue();
      expect(p.avatarOf(7), photo);
    });

    test('a pull-to-refresh looks the photos up again, keeping the old ones',
        () async {
      await p.fetchTasks();
      await pumpEventQueue();
      clearInteractions(service);

      final fresh = Uint8List.fromList([9, 9]);
      avatars().thenAnswer((_) async => {7: fresh});
      await p.refresh();
      expect(p.avatarOf(7), photo); // still the old one until the new lands
      await pumpEventQueue();

      verify(() => service.fetchUserAvatars([7, 9, 11])).called(1);
      expect(p.avatarOf(7), fresh);
    });

    test('reset() forgets every photo (a different account\'s ids differ)',
        () async {
      await p.fetchTasks();
      await pumpEventQueue();
      expect(p.avatarOf(7), photo);

      p.reset();
      expect(p.avatarOf(7), isNull);

      // ...and asks afresh for the next account.
      clearInteractions(service);
      await p.fetchTasks();
      await pumpEventQueue();
      verify(() => service.fetchUserAvatars([7, 9, 11])).called(1);
    });

    test('a lookup in flight when the account switches is dropped', () async {
      final gate = Completer<Map<int, Uint8List>>();
      avatars().thenAnswer((_) => gate.future);
      await p.fetchTasks();

      p.reset();
      gate.complete({7: photo}); // the OLD account's photos
      await pumpEventQueue();

      expect(p.avatarOf(7), isNull);
    });
  });
}
