/// Background refresh of the Map tab: tasks created / moved / reassigned in
/// Odoo must appear when the user comes back, without a loading screen, a new
/// GPS fix, or re-geocoding addresses that were already placed.
// The two platform-interface packages are geolocator's own dependencies; a
// test fake for the GPS plugin has to import them directly.
// ignore_for_file: depend_on_referenced_packages
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:mobo_feild_service/features/dashboard/model/dashboard_task_model.dart';
import 'package:mobo_feild_service/features/dashboard/services/dashboard_task_service.dart';
import 'package:mobo_feild_service/features/map/provider/map_provider.dart';
import 'package:mocktail/mocktail.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class MockDashboardTaskService extends Mock implements DashboardTaskService {}

/// A phone with GPS on, permission granted, sitting in Dubai.
class FakeGeolocator extends GeolocatorPlatform
    with MockPlatformInterfaceMixin {
  int fixes = 0;

  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;

  @override
  Future<LocationPermission> requestPermission() async =>
      LocationPermission.always;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    fixes++;
    return Position(
      longitude: 55.27,
      latitude: 25.2,
      timestamp: DateTime(2026, 11, 9),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      const Stream.empty();
}

/// A task whose customer already has coordinates.
DashboardTask pinned(int id, {String name = 'Task', double lat = 25.2}) =>
    DashboardTask(
      id: id,
      name: '$name $id',
      projectName: 'Field Service',
      stageName: 'New',
      assigneeName: 'Alice',
      partnerName: 'Client',
      partnerAddress: '$id Main St',
      deadline: '',
      scheduledStart: '',
      scheduledEnd: '',
      priority: 0,
      partnerLat: lat,
      partnerLng: 55.0 + id / 1000,
    );

/// A task with only an address -- it has to be geocoded to appear.
DashboardTask addressOnly(int id, {String address = '1 Unknown Rd'}) =>
    DashboardTask(
      id: id,
      name: 'Visit $id',
      projectName: 'Field Service',
      stageName: 'New',
      assigneeName: 'Alice',
      partnerName: 'Client',
      partnerAddress: address,
      deadline: '',
      scheduledStart: '',
      scheduledEnd: '',
      priority: 0,
      partnerLat: 0,
      partnerLng: 0,
    );

void main() {
  late FakeGeolocator gps;
  late MockDashboardTaskService service;
  late MapProvider provider;

  setUpAll(() {
    gps = FakeGeolocator();
    GeolocatorPlatform.instance = gps;
    registerFallbackValue(addressOnly(0));
  });

  When<Future<List<DashboardTask>>> fetch() =>
      when(() => service.fetchMyTasksUnresolved());

  /// Geocoder stub: places a task at a fixed point, like a hit would.
  void geocodesTo(double lat, double lng) {
    when(() => service.locateTask(any())).thenAnswer(
      (i) async => (i.positionalArguments.first as DashboardTask).withCoords(
        lat,
        lng,
      ),
    );
  }

  setUp(() {
    gps.fixes = 0;
    service = MockDashboardTaskService();
    provider = MapProvider(service: service);
  });
  tearDown(() => provider.dispose());

  test('does nothing until the map has loaded (the screen owns that)',
      () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(() => service.fetchMyTasksUnresolved());
  });

  test('is debounced right after a load', () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();
    await provider.refreshIfStale();
    verify(() => service.fetchMyTasksUnresolved()).called(1);
  });

  test('shows a task created in Odoo, without a loading screen or a new GPS '
      'fix', () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();
    expect(provider.state, MapLoadState.loaded);
    expect(gps.fixes, 1);

    fetch().thenAnswer((_) async => [pinned(1), pinned(2)]);
    final states = <MapLoadState>[];
    provider.addListener(() => states.add(provider.state));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.tasks.map((t) => t.id), unorderedEquals([1, 2]));
    expect(states, isNotEmpty);
    expect(states, everyElement(MapLoadState.loaded));
    expect(gps.fixes, 1);
  });

  test('removes a task deleted or reassigned in Odoo', () async {
    fetch().thenAnswer((_) async => [pinned(1), pinned(2)]);
    await provider.load();

    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.refreshIfStale(maxAge: Duration.zero);
    expect(provider.tasks.map((t) => t.id), [1]);
  });

  test('picks up an edit to a task already on the map', () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();

    fetch().thenAnswer((_) async => [pinned(1, name: 'Renamed')]);
    await provider.refreshIfStale(maxAge: Duration.zero);
    expect(provider.tasks.single.name, 'Renamed 1');
  });

  test('unchanged tasks do not rebuild the map', () async {
    fetch().thenAnswer((_) async => [pinned(1), pinned(2)]);
    await provider.load();
    var notified = 0;
    provider.addListener(() => notified++);
    await provider.refreshIfStale(maxAge: Duration.zero);
    expect(notified, 0);
  });

  test('a failed refresh keeps the pins and the loaded state', () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();

    fetch().thenThrow(Exception('502'));
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.state, MapLoadState.loaded);
    expect(provider.tasks.map((t) => t.id), [1]);
    expect(provider.error, isNull);
  });

  group('addresses that need geocoding', () {
    test('a task already placed is not geocoded again', () async {
      geocodesTo(25.0, 55.0);
      fetch().thenAnswer((_) async => [addressOnly(5)]);
      await provider.load();
      expect(provider.tasks.map((t) => t.id), [5]);
      verify(() => service.locateTask(any())).called(1);
      clearInteractions(service);

      await provider.refreshIfStale(maxAge: Duration.zero);

      verifyNever(() => service.locateTask(any()));
      expect(provider.tasks.single.partnerLat, 25.0);
    });

    test('a new task with only an address is geocoded and pinned', () async {
      geocodesTo(25.0, 55.0);
      fetch().thenAnswer((_) async => [pinned(1)]);
      await provider.load();

      fetch().thenAnswer((_) async => [pinned(1), addressOnly(9)]);
      await provider.refreshIfStale(maxAge: Duration.zero);

      expect(provider.tasks.map((t) => t.id), unorderedEquals([1, 9]));
      verify(() => service.locateTask(any())).called(1);
      expect(provider.isLocating, isFalse);
    });

    test('an address the geocoder could not place is not retried every time',
        () async {
      when(() => service.locateTask(any())).thenAnswer((_) async => null);
      fetch().thenAnswer((_) async => [pinned(1), addressOnly(7)]);
      await provider.load();
      verify(() => service.locateTask(any())).called(1);

      await provider.refreshIfStale(maxAge: Duration.zero);
      await provider.refreshIfStale(maxAge: Duration.zero);

      verifyNever(() => service.locateTask(any()));
      expect(provider.tasks.map((t) => t.id), [1]);
    });

    test('...but it is retried when its address changes', () async {
      when(() => service.locateTask(any())).thenAnswer((_) async => null);
      fetch().thenAnswer((_) async => [addressOnly(7, address: 'Typo Rd')]);
      await provider.load();
      clearInteractions(service);

      geocodesTo(25.0, 55.0);
      fetch().thenAnswer((_) async => [addressOnly(7, address: '7 Fixed Rd')]);
      await provider.refreshIfStale(maxAge: Duration.zero);

      verify(() => service.locateTask(any())).called(1);
      expect(provider.tasks.map((t) => t.id), [7]);
    });
  });

  test('tasks shrinking does not strand the list view on a missing page',
      () async {
    fetch().thenAnswer(
      (_) async => [for (var i = 1; i <= 25; i++) pinned(i)],
    );
    await provider.load();
    provider.setPage(2);
    expect(provider.currentPage, 2);

    fetch().thenAnswer((_) async => [for (var i = 1; i <= 5; i++) pinned(i)]);
    await provider.refreshIfStale(maxAge: Duration.zero);

    expect(provider.currentPage, 1);
    expect(provider.paginatedTasks, isNotEmpty);
  });

  test('is skipped while a pin\'s sheet is open (data must not shift under it)',
      () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();
    provider.selectCluster(provider.clusters.first);
    clearInteractions(service);

    await provider.refreshIfStale(maxAge: Duration.zero);
    verifyNever(() => service.fetchMyTasksUnresolved());

    // Closing the sheet lets the next trigger through.
    provider.selectCluster(null);
    fetch().thenAnswer((_) async => [pinned(1), pinned(2)]);
    await provider.refreshIfStale(maxAge: Duration.zero);
    expect(provider.tasks.length, 2);
  });

  test('an explicit reload supersedes an in-flight background refresh',
      () async {
    fetch().thenAnswer((_) async => [pinned(1)]);
    await provider.load();

    final stale = Future<List<DashboardTask>>.delayed(
      const Duration(milliseconds: 30),
      () => [pinned(99)],
    );
    fetch().thenAnswer((_) => stale);
    final background = provider.refreshIfStale(maxAge: Duration.zero);

    fetch().thenAnswer((_) async => [pinned(5)]);
    await provider.load();
    await background;

    expect(provider.tasks.map((t) => t.id), [5]);
  });
}
