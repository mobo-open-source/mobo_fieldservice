/// Background refresh of the Task tab for when the app comes back to the
/// foreground on it (selecting the tab already re-fetches).
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/tasks/model/task_filter.dart';
import 'package:mobo_feild_service/features/tasks/model/task_model.dart';
import 'package:mobo_feild_service/features/tasks/provider/task_provider.dart';
import 'package:mobo_feild_service/features/tasks/services/task_service.dart';
import 'package:mocktail/mocktail.dart';

class MockTaskService extends Mock implements TaskService {}

const _fsm = (warrantyEnabled: false, worksheetEnabled: false);

TaskModel task(int id) => TaskModel(
  id: id,
  name: 'Task $id',
  projectName: 'Field Service',
  stageName: 'New',
  assigneeName: 'Alice',
  createDate: '2026-01-01',
  partnerName: 'Client',
  partnerStreet: '1 Main St',
  partnerCity: 'Dubai',
  partnerCountry: 'UAE',
  partnerPhone: '',
  scheduledStart: '',
  scheduledEnd: '',
  deadline: '2030-12-31',
  priority: 0,
  description: '',
  allocatedHours: 0,
  effectiveHours: 0,
  remainingHours: 0,
  tagNames: '',
  underWarranty: false,
);

TaskPageResult page(List<TaskModel> t, {int? total}) =>
    TaskPageResult(tasks: t, total: total ?? t.length);

void main() {
  late MockTaskService service;
  late TaskProvider provider;

  When<Future<TaskPageResult>> fetch({int? offset}) => when(
    () => service.fetchTasksPaged(
      search: any(named: 'search'),
      stageFilter: any(named: 'stageFilter'),
      filters: any(named: 'filters'),
      // Not `offset ?? any(...)`: any() registers a matcher as a side effect,
      // so it must only run when no exact offset was asked for.
      // ignore: prefer_if_null_operators
      offset: offset == null ? any(named: 'offset') : offset,
      limit: any(named: 'limit'),
      includeWarranty: any(named: 'includeWarranty'),
      includeWorksheet: any(named: 'includeWorksheet'),
    ),
  );

  void verifyFetchCount(int n) => verify(
    () => service.fetchTasksPaged(
      search: any(named: 'search'),
      stageFilter: any(named: 'stageFilter'),
      filters: any(named: 'filters'),
      offset: any(named: 'offset'),
      limit: any(named: 'limit'),
      includeWarranty: any(named: 'includeWarranty'),
      includeWorksheet: any(named: 'includeWorksheet'),
    ),
  ).called(n);

  setUp(() {
    service = MockTaskService();
    when(() => service.fetchFsmSettings()).thenAnswer((_) async => _fsm);
    provider = TaskProvider(service: service);
  });
  tearDown(() => provider.dispose());

  test('does nothing before the first load', () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(
      () => service.fetchTasksPaged(
        search: any(named: 'search'),
        stageFilter: any(named: 'stageFilter'),
        filters: any(named: 'filters'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
        includeWarranty: any(named: 'includeWarranty'),
        includeWorksheet: any(named: 'includeWorksheet'),
      ),
    );
  });

  test('is debounced right after a load', () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.fetchTasks();
    await provider.refreshIfStale();
    verifyFetchCount(1);
  });

  test('picks up a task created in Odoo without ever showing the shimmer',
      () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.fetchTasks();

    fetch().thenAnswer((_) async => page([task(1), task(2)]));
    final loading = <bool>[];
    provider.addListener(() => loading.add(provider.isLoading));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.tasks.map((t) => t.id), [1, 2]);
    expect(provider.totalCount, 2);
    expect(loading, isNotEmpty);
    expect(loading, everyElement(isFalse));
  });

  test('a failed background refresh keeps the list, raises no error and does '
      'not retry (the next trigger is the retry)', () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.fetchTasks();
    clearInteractions(service);

    fetch().thenThrow(Exception('502'));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.tasks.map((t) => t.id), [1]);
    expect(provider.error, isNull);
    verifyFetchCount(1);
  });

  test('a manual load that fails still reports the error', () async {
    fetch().thenThrow(Exception('boom'));
    await provider.fetchTasks();
    expect(provider.error, isNotNull);
    expect(provider.tasks, isEmpty);
  });

  test('keeps the filters and page the user chose', () async {
    fetch().thenAnswer((_) async => page([task(1)], total: 45));
    await provider.setFilters({TaskFilterBy.myTasks, TaskFilterBy.overdue});
    await provider.goToPage(2);
    clearInteractions(service);

    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 2);
    expect(provider.selectedFilters, {
      TaskFilterBy.myTasks,
      TaskFilterBy.overdue,
    });
    verify(
      () => service.fetchTasksPaged(
        search: any(named: 'search'),
        stageFilter: any(named: 'stageFilter'),
        filters: {TaskFilterBy.myTasks, TaskFilterBy.overdue},
        offset: 20,
        limit: any(named: 'limit'),
        includeWarranty: any(named: 'includeWarranty'),
        includeWorksheet: any(named: 'includeWorksheet'),
      ),
    ).called(1);
  });

  test('recovers with page 1 when the current page was emptied in Odoo',
      () async {
    fetch().thenAnswer((_) async => page([task(1)], total: 45));
    await provider.fetchTasks();
    await provider.goToPage(2);

    fetch(offset: 20).thenAnswer((_) async => page(const [], total: 20));
    fetch(offset: 0).thenAnswer((_) async => page([task(7)], total: 20));
    await provider.refreshIfStale(maxAge: Duration.zero);
    await pumpEventQueue(); // the recovery load is fire-and-forget

    expect(provider.currentPage, 1);
    expect(provider.tasks.map((t) => t.id), [7]);
    expect(provider.isLoading, isFalse);
  });

  test('a user action during a background refresh wins', () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.fetchTasks();

    final slow = Completer<TaskPageResult>();
    fetch().thenAnswer((_) => slow.future);
    final background = provider.refreshIfStale(maxAge: Duration.zero);

    fetch().thenAnswer((_) async => page([task(5)]));
    await provider.setSearch('five');
    slow.complete(page([task(99)])); // older snapshot lands last
    await background;

    expect(provider.tasks.map((t) => t.id), [5]);
  });

  test('a result for the previous company is dropped after reset()',
      () async {
    fetch().thenAnswer((_) async => page([task(1)]));
    await provider.fetchTasks();

    final slow = Completer<TaskPageResult>();
    fetch().thenAnswer((_) => slow.future);
    final background = provider.refreshIfStale(maxAge: Duration.zero);
    provider.reset();
    slow.complete(page([task(99)]));
    await background;

    expect(provider.tasks, isEmpty);
    expect(provider.hasFetched, isFalse);
  });
}
