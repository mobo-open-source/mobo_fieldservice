/// Background refresh of the Assignees list: people added / renamed / removed
/// in Odoo must show up when the user comes back to the tab, without a
/// shimmer, without losing their page, and without a failure blanking the
/// list that is on screen.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/employee/model/employee_model.dart';
import 'package:mobo_feild_service/features/employee/provider/employee_provider.dart';
import 'package:mobo_feild_service/features/employee/service/employee_service.dart';
import 'package:mocktail/mocktail.dart';

class MockAssigneeService extends Mock implements AssigneeService {}

AssigneeModel person(int id) => AssigneeModel(
  id: id,
  name: 'Person $id',
  email: 'p$id@example.com',
  phone: '',
  jobTitle: 'Engineer',
  department: 'Field',
  manager: 'Boss',
  avatar: [],
);

AssigneePageResult page(List<AssigneeModel> a, {int? total}) =>
    AssigneePageResult(assignees: a, total: total ?? a.length);

void main() {
  late MockAssigneeService service;
  late AssigneeProvider provider;

  When<Future<AssigneePageResult>> fetch({int? offset}) => when(
    () => service.fetchAssigneesPaged(
      search: any(named: 'search'),
      filters: any(named: 'filters'),
      // Not `offset ?? any(...)`: any() registers a matcher as a side effect,
      // so it must only run when no exact offset was asked for.
      // ignore: prefer_if_null_operators
      offset: offset == null ? any(named: 'offset') : offset,
      limit: any(named: 'limit'),
    ),
  );

  void verifyFetchCount(int n) => verify(
    () => service.fetchAssigneesPaged(
      search: any(named: 'search'),
      filters: any(named: 'filters'),
      offset: any(named: 'offset'),
      limit: any(named: 'limit'),
    ),
  ).called(n);

  setUp(() {
    service = MockAssigneeService();
    provider = AssigneeProvider(service: service);
  });
  tearDown(() => provider.dispose());

  test('does nothing before the first load (the screen owns that)', () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(
      () => service.fetchAssigneesPaged(
        search: any(named: 'search'),
        filters: any(named: 'filters'),
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
      ),
    );
  });

  test('is debounced right after a load', () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();
    await provider.refreshIfStale();
    verifyFetchCount(1);
  });

  test('picks up a person added in Odoo without ever showing the shimmer',
      () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();

    fetch().thenAnswer((_) async => page([person(1), person(2)]));
    final loading = <bool>[];
    provider.addListener(() => loading.add(provider.isLoading));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.assignees.map((a) => a.id), [1, 2]);
    expect(provider.totalCount, 2);
    expect(loading, isNotEmpty);
    expect(loading, everyElement(isFalse));
  });

  test('a failed background refresh leaves the list and raises no error',
      () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();

    fetch().thenThrow(Exception('502 Bad Gateway'));
    var notified = 0;
    provider.addListener(() => notified++);
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.assignees.map((a) => a.id), [1]);
    expect(provider.error, isNull);
    expect(provider.isLoading, isFalse);
    expect(notified, 0);
  });

  test('a user-initiated load that fails still reports the error', () async {
    fetch().thenThrow(Exception('boom'));
    await provider.fetchAssignees();
    expect(provider.error, isNotNull);
    expect(provider.assignees, isEmpty);
    // ...and nothing about it is marked as loaded, so the screen retries.
    expect(provider.hasFetched, isFalse);
  });

  test('stays on the page and search the user is viewing', () async {
    fetch().thenAnswer((_) async => page([person(1)], total: 45));
    await provider.fetchAssignees();
    await provider.nextPage();
    expect(provider.currentPage, 2);

    clearInteractions(service);
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 2);
    verify(
      () => service.fetchAssigneesPaged(
        search: any(named: 'search'),
        filters: any(named: 'filters'),
        offset: 20,
        limit: any(named: 'limit'),
      ),
    ).called(1);
  });

  test('steps back when people removed in Odoo emptied the current page',
      () async {
    fetch().thenAnswer((_) async => page([person(1)], total: 45));
    await provider.fetchAssignees();
    await provider.nextPage();

    fetch(offset: 20).thenAnswer((_) async => page(const [], total: 20));
    fetch(offset: 0).thenAnswer((_) async => page([person(7)], total: 20));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 1);
    expect(provider.assignees.map((a) => a.id), [7]);
    expect(provider.totalCount, 20);
  });

  test('keeps page and list consistent if the step-back read fails',
      () async {
    fetch().thenAnswer((_) async => page([person(1)], total: 45));
    await provider.fetchAssignees();
    await provider.nextPage();

    fetch(offset: 20).thenAnswer((_) async => page(const [], total: 20));
    fetch(offset: 0).thenThrow(Exception('network'));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 2);
    expect(provider.assignees.map((a) => a.id), [1]);
  });

  test('a user action during a background refresh wins', () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();

    final slow = Completer<AssigneePageResult>();
    fetch().thenAnswer((_) => slow.future);
    final background = provider.refreshIfStale(maxAge: Duration.zero);

    fetch().thenAnswer((_) async => page([person(5)]));
    await provider.setSearch('five');
    slow.complete(page([person(99)])); // older snapshot lands last
    await background;

    expect(provider.assignees.map((a) => a.id), [5]);
  });

  test('a result for the previous company is dropped after reset()',
      () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();

    final slow = Completer<AssigneePageResult>();
    fetch().thenAnswer((_) => slow.future);
    final background = provider.refreshIfStale(maxAge: Duration.zero);
    provider.reset();
    slow.complete(page([person(99)]));
    await background;

    expect(provider.assignees, isEmpty);
    expect(provider.hasFetched, isFalse);
  });

  test('a later successful refresh clears a stale error and shows the data',
      () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();

    fetch().thenThrow(Exception('blip'));
    await provider.fetchAssignees(); // user retry fails -> error state
    expect(provider.error, isNotNull);

    fetch().thenAnswer((_) async => page([person(1), person(2)]));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.error, isNull);
    expect(provider.assignees.map((a) => a.id), [1, 2]);
  });

  test('overlapping refreshes run once', () async {
    fetch().thenAnswer((_) async => page([person(1)]));
    await provider.fetchAssignees();
    clearInteractions(service);

    final gate = Completer<void>();
    fetch().thenAnswer((_) async {
      await gate.future;
      return page([person(1)]);
    });
    final a = provider.refreshIfStale(maxAge: Duration.zero);
    final b = provider.refreshIfStale(maxAge: Duration.zero);
    gate.complete();
    await Future.wait([a, b]);

    verifyFetchCount(1);
  });
}
