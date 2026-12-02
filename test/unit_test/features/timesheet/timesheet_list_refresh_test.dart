/// Background refresh of the timesheet list: entries added/changed/removed on
/// the Odoo side must show up when the user returns to the tab, without a
/// shimmer, without losing their page, and without a failure blanking the
/// list that is already on screen.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/timesheet/model/timesheet_entry_model.dart';
import 'package:mobo_feild_service/features/timesheet/provider/timesheet_list_provider.dart';
import 'package:mobo_feild_service/features/timesheet/services/timesheet_list_service.dart';
import 'package:mocktail/mocktail.dart';

class MockTimesheetListService extends Mock implements TimesheetListService {}

TimesheetEntry entry(int id) => TimesheetEntry(
  id: id,
  taskName: 'Task $id',
  projectName: 'Field Service',
  description: 'Work $id',
  hours: 1,
  date: '2026-11-09',
  taskId: 10,
  projectId: 20,
);

void main() {
  setUpAll(() => registerFallbackValue(TimesheetDateFilter.all));

  late MockTimesheetListService service;
  late TimesheetListProvider provider;

  Future<(int, List<TimesheetEntry>)> Function(Invocation) answer(
    int count,
    List<TimesheetEntry> entries,
  ) => (_) async => (count, entries);

  When<Future<(int, List<TimesheetEntry>)>> fetch({Object? page}) => when(
    () => service.fetchPaged(
      page: page == null ? any(named: 'page') : page as int,
      search: any(named: 'search'),
      dateFilter: any(named: 'dateFilter'),
    ),
  );

  void verifyFetchCount(int n) => verify(
    () => service.fetchPaged(
      page: any(named: 'page'),
      search: any(named: 'search'),
      dateFilter: any(named: 'dateFilter'),
    ),
  ).called(n);

  setUp(() {
    service = MockTimesheetListService();
    provider = TimesheetListProvider(service: service);
  });
  tearDown(() => provider.dispose());

  test('does nothing before the first load (the screen owns that)', () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(
      () => service.fetchPaged(
        page: any(named: 'page'),
        search: any(named: 'search'),
        dateFilter: any(named: 'dateFilter'),
      ),
    );
  });

  test('is debounced: a refresh right after a load does not hit the server',
      () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.init();
    await provider.refreshIfStale(); // default 10s window
    verifyFetchCount(1);
  });

  test('picks up an entry added in Odoo, without ever showing the shimmer',
      () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.init();
    expect(provider.entries.map((e) => e.id), [1]);

    fetch().thenAnswer(answer(2, [entry(2), entry(1)]));
    final loadingStates = <bool>[];
    provider.addListener(() => loadingStates.add(provider.isLoading));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.entries.map((e) => e.id), [2, 1]);
    expect(provider.totalCount, 2);
    expect(loadingStates, isNotEmpty);
    expect(loadingStates, everyElement(isFalse));
  });

  test('a failed background refresh leaves the list and raises no error',
      () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.init();

    fetch().thenThrow(Exception('502 Bad Gateway'));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.entries.map((e) => e.id), [1]);
    expect(provider.error, isNull);
    expect(provider.isLoading, isFalse);
  });

  test('a user-initiated load that fails still reports the error', () async {
    fetch().thenThrow(Exception('boom'));
    await provider.init();
    expect(provider.error, isNotNull);
    expect(provider.entries, isEmpty);
  });

  test('stays on the page the user is viewing', () async {
    fetch().thenAnswer(answer(45, [entry(1)]));
    await provider.init();
    await provider.nextPage();
    expect(provider.currentPage, 2);

    clearInteractions(service);
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 2);
    verify(
      () => service.fetchPaged(
        page: 2,
        search: any(named: 'search'),
        dateFilter: any(named: 'dateFilter'),
      ),
    ).called(1);
  });

  test('steps back when records deleted in Odoo emptied the current page',
      () async {
    fetch().thenAnswer(answer(45, [entry(1)]));
    await provider.init();
    await provider.nextPage();
    expect(provider.currentPage, 2);

    // Now only 20 records exist: page 2 is empty, page 1 has them.
    fetch(page: 2).thenAnswer(answer(20, const []));
    fetch(page: 1).thenAnswer(answer(20, [entry(7)]));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 1);
    expect(provider.entries.map((e) => e.id), [7]);
    expect(provider.totalCount, 20);
  });

  test('keeps page and entries consistent if the step-back fetch fails',
      () async {
    fetch().thenAnswer(answer(45, [entry(1)]));
    await provider.init();
    await provider.nextPage();

    fetch(page: 2).thenAnswer(answer(20, const []));
    fetch(page: 1).thenThrow(Exception('network'));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 2);
    expect(provider.entries.map((e) => e.id), [1]);
  });

  test('overlapping refreshes run once', () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.init();
    clearInteractions(service);

    final gate = Completer<void>();
    fetch().thenAnswer((_) async {
      await gate.future;
      return (1, [entry(1)]);
    });
    final a = provider.refreshIfStale(maxAge: Duration.zero);
    final b = provider.refreshIfStale(maxAge: Duration.zero);
    gate.complete();
    await Future.wait([a, b]);

    verifyFetchCount(1);
  });

  test('reset() forgets the load time so the next tab visit cannot be skipped',
      () async {
    fetch().thenAnswer(answer(1, [entry(1)]));
    await provider.init();
    provider.reset();
    // After a reset the screen reloads; refreshIfStale defers to it.
    clearInteractions(service);
    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(
      () => service.fetchPaged(
        page: any(named: 'page'),
        search: any(named: 'search'),
        dateFilter: any(named: 'dateFilter'),
      ),
    );
  });
}
