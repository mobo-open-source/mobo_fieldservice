import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../../../core/services/odoo_session_manager.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../../dashboard/model/dashboard_task_model.dart';
import '../../dashboard/services/dashboard_task_service.dart';
import 'package:mobo_feild_service/core/const/map_endpoints.dart';

/// Loading phases of the map screen.
///
/// [permissionDenied] is used when location services are off or the permission
/// was refused, since the map cannot be centred without a position.
enum MapLoadState { idle, loading, loaded, error, permissionDenied }
/// How the tasks are presented: on the map or as a paginated list.
enum MapViewMode { map, list }
/// Result of attempting to start in-app navigation.
///
/// - [ok]: navigation started.
/// - [noCoords]: the task has no usable coordinates (external maps can still be
///   opened if an address is present).
/// - [noUserLocation]: the user's position is unknown.
/// - [routeUnavailable]: no routing server returned a route.
enum NavStartResult { ok, noCoords, noUserLocation, routeUnavailable }

/// Returns whether [lat]/[lng] are finite, within valid ranges and not the (0, 0) placeholder.
bool _isValidLatLng(double lat, double lng) {
  return lat.isFinite &&
      lng.isFinite &&
      lat >= -90 &&
      lat <= 90 &&
      lng >= -180 &&
      lng <= 180 &&
      !(lat == 0.0 && lng == 0.0);
}

/// A group of tasks that share (approximately) the same map location.
class TaskCluster {
  /// Map position shared by all [tasks] in the cluster.
  final LatLng position;
  /// Tasks located at [position].
  final List<DashboardTask> tasks;
  const TaskCluster({required this.position, required this.tasks});
  /// Whether the cluster holds exactly one task.
  bool get isSingle => tasks.length == 1;
}

/// State holder for the map tab.
///
/// Loads the user's tasks and GPS position, places tasks on the map (geocoding
/// addresses in the background), clusters co-located tasks, handles searching
/// and pagination for the list mode, fetches routes from public OSRM servers and
/// runs in-app navigation with off-route rerouting and arrival detection.
class MapProvider extends ChangeNotifier {
  /// Service used to fetch the user's tasks and to geocode their addresses.
  final DashboardTaskService _service;

  /// Creates the provider, optionally with an injected [service] (useful for tests).
  MapProvider({DashboardTaskService? service})
    : _service = service ?? DashboardTaskService();

  /// Throttles quiet background refreshes (see [refreshIfStale]).
  final SilentRefreshGate _gate = SilentRefreshGate();

  /// Tasks whose address the geocoder couldn't place, with the address it
  /// tried. A background refresh skips them (they would just fail again, and
  /// flash the "locating" indicator every time); an explicit [load] retries.
  final Map<int, String> _unplaceable = {};

  /// Current load phase exposed through [state].
  MapLoadState _state = MapLoadState.idle;
  MapLoadState get state => _state;

  /// Latest GPS fix of the user, exposed through [userPosition].
  Position? _userPosition;
  Position? get userPosition => _userPosition;

  /// The user's position as a [LatLng], or null when unknown or invalid.
  LatLng? get userLatLng {
    final p = _userPosition;
    if (p == null) return null;
    if (!_isValidLatLng(p.latitude, p.longitude)) return null;
    return LatLng(p.latitude, p.longitude);
  }

  /// Horizontal accuracy of the last GPS fix, in metres (drawn as a circle
  /// around the user's dot). Null until there is a fix.
  double? get userAccuracy {
    final a = _userPosition?.accuracy;
    return (a != null && a.isFinite && a > 0) ? a : null;
  }

  /// Heading in degrees while the user is actually moving, else null (a
  /// stationary phone's compass heading jitters, so no arrow is drawn).
  double? get movingHeading {
    final p = _userPosition;
    if (p == null) return null;
    final moving = p.speed.isFinite && p.speed > 1.0;
    return (moving && p.heading.isFinite && p.heading >= 0) ? p.heading : null;
  }

  /// Addresses still being placed on the map (see [load]).
  int _locatingTotal = 0;
  int _locatingDone = 0;
  /// Whether some task addresses are still waiting to be geocoded.
  bool get isLocating => _locatingDone < _locatingTotal;
  int get locatingTotal => _locatingTotal;
  int get locatingDone => _locatingDone;

  /// Incremented on every load/refresh/reset so results of superseded async work can be discarded.
  int _loadToken = 0;
  /// Whether the Map tab currently wants live location updates (see [setLiveTracking]).
  bool _liveWanted = false;

  /// Polyline of the current route, empty when there is none.
  List<LatLng> _routePoints = [];
  List<LatLng> get routePoints => _routePoints;

  /// Text used to filter tasks in list mode.
  String _searchQuery = '';
  String get searchQuery => _searchQuery;

  /// 1-based page shown in list mode.
  int _currentPage = 1;
  int get currentPage => _currentPage;

  /// See TaskProvider's identical constant for why 20 -- the prev/next
  /// arrows only appear once totalPages > 1, so this is what makes them
  /// show exactly above 20 records and stay hidden at or below (the
  /// record-count pill itself always shows).
  static const int _pageSize = 20;

  /// Tasks matching [searchQuery] by name, customer, address, project or stage (all tasks when the query is empty).
  List<DashboardTask> get filteredTasks {
    if (_searchQuery.isEmpty) {
      return _tasks;
    }
    final q = _searchQuery.toLowerCase();
    return _tasks.where((t) {
      return t.name.toLowerCase().contains(q) ||
          t.partnerName.toLowerCase().contains(q) ||
          t.partnerAddress.toLowerCase().contains(q) ||
          t.projectName.toLowerCase().contains(q) ||
          t.stageName.toLowerCase().contains(q);
    }).toList();
  }

  /// Number of list pages for [filteredTasks]; at least 1, even when empty.
  int get totalPages {
    final count = filteredTasks.length;
    if (count == 0) return 1;
    return (count / _pageSize).ceil();
  }

  /// Text for the pagination pill, e.g. `1–20 / 45`, or `0 / 0` when there are no tasks.
  String get paginationText {
    final count = filteredTasks.length;
    if (count == 0) return '0 / 0';
    final from = (_currentPage - 1) * _pageSize + 1;
    final to   = (_currentPage * _pageSize < count)
        ? _currentPage * _pageSize
        : count;
    return '$from–$to / $count';
  }

  /// The slice of [filteredTasks] for the current page.
  List<DashboardTask> get paginatedTasks {
    final list = filteredTasks;
    final startIndex = (_currentPage - 1) * _pageSize;
    if (startIndex >= list.length) return [];
    final endIndex = startIndex + _pageSize;
    return list.sublist(
      startIndex,
      endIndex > list.length ? list.length : endIndex,
    );
  }

  /// Sets the search filter, returns to the first page and notifies listeners.
  void setSearchQuery(String query) {
    _searchQuery = query;
    _currentPage = 1;
    notifyListeners();
  }

  /// Moves to [page] when it is within range and notifies listeners.
  void setPage(int page) {
    if (page < 1 || page > totalPages) return;
    _currentPage = page;
    notifyListeners();
  }

  /// OSRM driving-route servers, tried in order: if one is down or
  /// rate-limiting, the next is tried instead of showing "no route".
  /// Configurable at build time, see [MapEndpoints].
  static final _routingServers = MapEndpoints.routingServers;
  /// User agent sent to the routing servers, whose usage policies ask clients to identify themselves.
  static const _userAgent = 'MoboFieldService/1.0 (com.cybrosys.mobo_feild_service)';
  /// Incremented to invalidate in-flight route requests so a slow answer cannot draw a stale route.
  int _routeRequestId = 0;

  /// Fetches a driving route from the user's position to [destination] and stores it.
  ///
  /// Tries each routing server in turn, keeping the route geometry, distance and
  /// duration of the first valid answer. If every server fails, the previous route
  /// is cleared. Results of superseded requests are ignored.
  Future<void> fetchRoute(LatLng destination) async {
    final start = userLatLng;
    if (start == null) return;
    final requestId = ++_routeRequestId;

    for (final server in _routingServers) {
      try {
        final url = '$server/'
            '${start.longitude},${start.latitude};'
            '${destination.longitude},${destination.latitude}'
            '?overview=full&geometries=geojson&alternatives=false&steps=false';
        final response = await http
            .get(Uri.parse(url), headers: {'User-Agent': _userAgent})
            .timeout(const Duration(seconds: 9));
        // A newer request (another pin, or navigation stopped) supersedes
        // this one: don't let a slow answer draw the wrong route.
        if (requestId != _routeRequestId) return;
        if (response.statusCode != 200) continue;
        final data = json.decode(response.body);
        if (data['code'] != 'Ok' ||
            data['routes'] is! List ||
            (data['routes'] as List).isEmpty) {
          continue;
        }
        final route = data['routes'][0];
        final coordinates = route['geometry']['coordinates'] as List;
        final points = coordinates
            .map((c) {
              final lat = (c[1] as num?)?.toDouble() ?? double.nan;
              final lng = (c[0] as num?)?.toDouble() ?? double.nan;
              return _isValidLatLng(lat, lng) ? LatLng(lat, lng) : null;
            })
            .whereType<LatLng>()
            .toList();
        if (points.length < 2) continue;
        _routePoints = points;
        _routeDistanceMeters = (route['distance'] as num?)?.toDouble() ?? 0;
        _routeDurationSeconds = (route['duration'] as num?)?.toDouble() ?? 0;
        notifyListeners();
        return;
      } catch (_) {
        if (requestId != _routeRequestId) return;
      }
    }
    // Every server failed: clear the stale route rather than keep a wrong one.
    if (requestId == _routeRequestId) {
      _routePoints = [];
      _routeDistanceMeters = 0;
      _routeDurationSeconds = 0;
      notifyListeners();
    }
  }


  // Result of attempting to start in-app navigation.
  // - [ok]: nav started.
  // - [noCoords]: task has no lat/lon (can still open external maps if address present).
  // - [noUserLocation]: user position unknown.
  // - [routeUnavailable]: OSRM couldn't return a route.
  /// Whether in-app navigation is active.
  bool _isNavigating = false;
  bool get isNavigating => _isNavigating;

  /// Task being navigated to, if any.
  DashboardTask? _navTask;
  DashboardTask? get navTask => _navTask;

  /// Coordinates of the navigation destination, if any.
  LatLng? _navDestination;
  LatLng? get navDestination => _navDestination;

  /// Distance of the current route in metres (updated to the remaining distance while navigating).
  double _routeDistanceMeters = 0;
  double get routeDistanceMeters => _routeDistanceMeters;

  /// Estimated duration of the current route in seconds (updated while navigating).
  double _routeDurationSeconds = 0;
  double get routeDurationSeconds => _routeDurationSeconds;

  /// Last known valid heading of the user, in degrees.
  double _userHeading = 0;
  double get userHeading => _userHeading;

  /// Whether the user has come within the arrival threshold of the destination.
  bool _arrived = false;
  bool get arrived => _arrived;

  /// Live location subscription, active only while needed (see [_syncPositionStream]).
  StreamSubscription<Position>? _positionSub;
  /// Time of the last automatic reroute, used to enforce [_rerouteCooldown].
  DateTime _lastReroute = DateTime.fromMillisecondsSinceEpoch(0);
  /// Geodesic distance calculator.
  static const _distance = Distance();
  /// Distance from the route beyond which the user is considered off-route.
  static const double _offRouteThresholdMeters = 50;
  /// Distance to the destination at which navigation counts as arrived.
  static const double _arrivalThresholdMeters = 30;
  /// Minimum time between automatic reroutes.
  static const Duration _rerouteCooldown = Duration(seconds: 10);

  /// Starts in-app navigation to [task].
  ///
  /// Validates the task's coordinates and the user's position, fetches the route
  /// and starts the live position stream. If no route can be fetched, the
  /// navigation state is rolled back and [NavStartResult.routeUnavailable] is
  /// returned.
  Future<NavStartResult> startNavigation(DashboardTask task) async {
    if (!_isValidLatLng(task.partnerLat, task.partnerLng)) {
      return NavStartResult.noCoords;
    }
    final user = userLatLng;
    if (user == null || !_isValidLatLng(user.latitude, user.longitude)) {
      return NavStartResult.noUserLocation;
    }
    _navTask = task;
    _navDestination = LatLng(task.partnerLat, task.partnerLng);
    _isNavigating = true;
    _arrived = false;
    _selectedCluster = null;
    await fetchRoute(_navDestination!);
    if (_routePoints.isEmpty) {
      // Route fetch failed — roll back nav state.
      _isNavigating = false;
      _navTask = null;
      _navDestination = null;
      notifyListeners();
      return NavStartResult.routeUnavailable;
    }
    _startPositionStream();
    notifyListeners();
    return NavStartResult.ok;
  }

  /// Ends navigation, clears the route and keeps the position stream only if the live map still needs it.
  void stopNavigation() {
    _routeRequestId++;
    _isNavigating = false;
    _navTask = null;
    _navDestination = null;
    _routePoints = [];
    _routeDistanceMeters = 0;
    _routeDurationSeconds = 0;
    _arrived = false;
    // Keep the position stream only if the live map still wants it.
    _positionSub?.cancel();
    _positionSub = null;
    _syncPositionStream();
    notifyListeners();
  }

  /// (Re)subscribes to live position updates, using finer settings while navigating.
  void _startPositionStream() {
    _positionSub?.cancel();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: LocationSettings(
        accuracy: _isNavigating
            ? LocationAccuracy.bestForNavigation
            : LocationAccuracy.high,
        distanceFilter: _isNavigating ? 5 : 8,
      ),
    ).listen(_onPositionUpdate, onError: (_) {});
  }

  /// Live location while the Map tab is open (and during navigation): the
  /// user's dot follows them, and tasks can be measured from where they
  /// really are. Stopped when the tab is left, to save battery.
  void setLiveTracking(bool on) {
    _liveWanted = on;
    _syncPositionStream();
  }

  /// Starts or stops the position stream depending on whether navigation or the loaded live map needs it.
  void _syncPositionStream() {
    final need = _isNavigating || (_liveWanted && _state == MapLoadState.loaded);
    if (need && _positionSub == null) {
      _startPositionStream();
    } else if (!need && _positionSub != null) {
      _positionSub!.cancel();
      _positionSub = null;
    }
  }

  /// Handles a new GPS fix.
  ///
  /// Drops invalid fixes and much less accurate ones than the current fix (to stop
  /// the dot jumping). While navigating, detects arrival, reroutes when the user
  /// strays off the route (rate-limited) and otherwise updates the remaining
  /// distance and ETA.
  void _onPositionUpdate(Position pos) {
    if (!_isValidLatLng(pos.latitude, pos.longitude)) return;

    // Ignore a much worse fix than the one we already have (a network/cell
    // fix after a good GPS one makes the dot jump hundreds of metres).
    final prev = _userPosition;
    if (prev != null &&
        pos.accuracy.isFinite &&
        prev.accuracy.isFinite &&
        pos.accuracy > 100 &&
        pos.accuracy > prev.accuracy * 2) {
      return;
    }
    _userPosition = pos;
    if (pos.heading.isFinite && pos.heading >= 0) _userHeading = pos.heading;

    if (_isNavigating && _navDestination != null) {
      final user = LatLng(pos.latitude, pos.longitude);

      // Arrival check
      final distToDest = _distance.as(LengthUnit.Meter, user, _navDestination!);
      if (distToDest <= _arrivalThresholdMeters && !_arrived) {
        _arrived = true;
        notifyListeners();
        return;
      }

      // Off-route check + cooldown-guarded reroute
      if (_routePoints.isNotEmpty) {
        final offBy = _distanceFromRoute(user);
        final now = DateTime.now();
        if (offBy > _offRouteThresholdMeters &&
            now.difference(_lastReroute) > _rerouteCooldown) {
          _lastReroute = now;
          fetchRoute(_navDestination!);
        } else {
          // Update remaining distance/ETA from current position
          _updateRemaining(user);
        }
      }
    }
    notifyListeners();
  }

  /// Returns the distance in metres from [p] to the nearest point of the route.
  double _distanceFromRoute(LatLng p) {
    double best = double.infinity;
    for (final r in _routePoints) {
      final d = _distance.as(LengthUnit.Meter, p, r);
      if (d < best) best = d;
    }
    return best;
  }

  /// Recomputes the remaining distance and ETA from [user]'s position along the route.
  ///
  /// The ETA keeps the average speed of the originally fetched route.
  void _updateRemaining(LatLng user) {
    if (_routePoints.length < 2) return;
    // Find closest segment index, then sum remaining segment lengths.
    int closest = 0;
    double bestD = double.infinity;
    for (var i = 0; i < _routePoints.length; i++) {
      final d = _distance.as(LengthUnit.Meter, user, _routePoints[i]);
      if (d < bestD) {
        bestD = d;
        closest = i;
      }
    }
    double remaining = bestD;
    for (var i = closest; i < _routePoints.length - 1; i++) {
      remaining += _distance.as(
        LengthUnit.Meter,
        _routePoints[i],
        _routePoints[i + 1],
      );
    }
    // Preserve ETA pace using original speed ratio.
    if (_routeDistanceMeters > 0) {
      final speed = _routeDistanceMeters /
          (_routeDurationSeconds == 0 ? 1 : _routeDurationSeconds);
      _routeDurationSeconds = speed > 0 ? remaining / speed : 0;
    }
    _routeDistanceMeters = remaining;
  }

  /// Cancels the live location subscription.
  @override
  void dispose() {
    _positionSub?.cancel();
    super.dispose();
  }

  /// Tasks that currently have a map location.
  List<DashboardTask> _tasks = [];
  List<DashboardTask> get tasks => _tasks;

  /// Clusters: tasks grouped by identical coordinates
  List<TaskCluster> get clusters => _buildClusters(_tasks);

  /// Selected cluster (shown in bottom sheet)
  TaskCluster? _selectedCluster;
  TaskCluster? get selectedCluster => _selectedCluster;

  /// Current presentation mode (see [MapViewMode]).
  MapViewMode _viewMode = MapViewMode.map;
  MapViewMode get viewMode => _viewMode;
  bool get isListMode => _viewMode == MapViewMode.list;

  /// Switches between map and list mode and notifies listeners.
  void setViewMode(MapViewMode mode) {
    if (_viewMode == mode) return;
    _viewMode = mode;
    notifyListeners();
  }

  /// Message of the last load failure, if any.
  String? _error;
  String? get error => _error;

  /// Groups [tasks] with valid coordinates into clusters of identical positions (rounded to about 1 m).
  List<TaskCluster> _buildClusters(List<DashboardTask> tasks) {
    final Map<String, List<DashboardTask>> map = {};
    for (final t in tasks) {
      if (!_isValidLatLng(t.partnerLat, t.partnerLng)) continue;
      // Round to 5 decimal places (~1m precision) to group truly co-located tasks
      final key = '${t.partnerLat.toStringAsFixed(5)},${t.partnerLng.toStringAsFixed(5)}';
      map.putIfAbsent(key, () => []).add(t);
    }
    return map.entries.map((e) {
      final first = e.value.first;
      return TaskCluster(
        position: LatLng(first.partnerLat, first.partnerLng),
        tasks: e.value,
      );
    }).toList();
  }

  /// Loads the user's position and tasks.
  ///
  /// Tasks that already have coordinates are shown immediately; the rest are
  /// geocoded one at a time in the background and added as they resolve. Results
  /// of a superseded load are discarded.
  Future<void> load() async {
    final token = ++_loadToken;
    _state = MapLoadState.loading;
    _error = null;
    _locatingTotal = 0;
    _locatingDone = 0;
    _unplaceable.clear();
    notifyListeners();

    final pos = await _getPosition();
    if (token != _loadToken) return;
    if (pos == null) {
      _state = MapLoadState.permissionDenied;
      notifyListeners();
      return;
    }
    _userPosition = pos;

    try {
      final all = await _service.fetchMyTasksUnresolved();
      if (token != _loadToken) return;

      // Tasks whose customer already has coordinates are pinned straight
      // away; the rest are geocoded one by one in the background (the public
      // geocoder allows about one request a second) and pinned as they
      // resolve, instead of leaving the whole map blank until all are done.
      final located = all.where(DashboardTaskService.hasCoords).toList();
      final pending = all
          .where((t) =>
              !DashboardTaskService.hasCoords(t) &&
              t.partnerAddress.trim().isNotEmpty)
          .toList();
      _tasks = located;
      _locatingTotal = pending.length;
      _locatingDone = 0;
      _state = MapLoadState.loaded;
      _gate.markFresh();
      _syncPositionStream();
      notifyListeners();

      for (final task in pending) {
        final placed = await _service.locateTask(task);
        if (token != _loadToken) return;
        _locatingDone++;
        if (placed != null) {
          _tasks = [..._tasks, placed];
        } else {
          _unplaceable[task.id] = task.partnerAddress;
        }
        notifyListeners();
      }
    } catch (e) {
      if (token != _loadToken) return;
      _error = e.toString();
      _state = MapLoadState.error;
      notifyListeners();
    }
  }

  /// Gets the current position, requesting permission if needed.
  ///
  /// Returns null when location services are disabled, permission is denied or
  /// the lookup fails.
  Future<Position?> _getPosition() async {
    try {
      bool enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
    } catch (_) {
      return null;
    }
  }

  /// Selects [cluster] (or clears the selection when null) and fetches or clears the preview route.
  ///
  /// Ignored while navigating.
  void selectCluster(TaskCluster? cluster) {
    if (_isNavigating) return;
    _selectedCluster = cluster;
    if (cluster != null) {
      fetchRoute(cluster.position);
    } else {
      _routeRequestId++;
      _routePoints = [];
      _routeDistanceMeters = 0;
      _routeDurationSeconds = 0;
    }
    notifyListeners();
  }

  /// Quietly re-reads the user's tasks so ones created, moved or reassigned
  /// in Odoo appear on the map when they come back to this tab, without a
  /// reload.
  ///
  /// Unlike [load]/[refresh] it keeps the map, view mode and camera as they
  /// are (no loading screen, no new GPS fix), reuses the coordinates already
  /// worked out for a task instead of geocoding its address again, and only
  /// rebuilds if the tasks actually changed. A failed request leaves the map
  /// alone.
  ///
  /// A no-op unless the map is fully loaded, and while the user is navigating
  /// or has a pin's sheet open -- the data under those shouldn't shift.
  Future<void> refreshIfStale({
    Duration maxAge = SilentRefreshGate.defaultMaxAge,
  }) async {
    // The first load failed (at start-up, a dropped request...): coming to
    // the tab tries it again instead of leaving the error until a restart.
    if (_state == MapLoadState.error) {
      await load();
      return;
    }
    if (_state != MapLoadState.loaded ||
        _isNavigating ||
        _selectedCluster != null ||
        isLocating) {
      return;
    }
    await _gate.run(() async {
      final token = _loadToken;
      final all = await _service.fetchMyTasksUnresolved();
      if (token != _loadToken) return false;

      // Keep a task's pin where it already is while its address is
      // unchanged: geocoding is slow and rate-limited.
      final placed = {for (final t in _tasks) t.id: t};
      final located = <DashboardTask>[];
      final pending = <DashboardTask>[];
      for (final t in all) {
        final before = placed[t.id];
        if (DashboardTaskService.hasCoords(t)) {
          located.add(t);
        } else if (before != null &&
            before.partnerAddress == t.partnerAddress &&
            DashboardTaskService.hasCoords(before)) {
          located.add(
            t.withCoords(
              before.partnerLat,
              before.partnerLng,
              approximate: before.locationApproximate,
            ),
          );
        } else if (t.partnerAddress.trim().isNotEmpty &&
            _unplaceable[t.id] != t.partnerAddress) {
          pending.add(t);
        }
      }

      final changed =
          !DashboardTask.sameSet(_tasks, located) || pending.isNotEmpty;
      if (changed) {
        _tasks = located;
        _locatingTotal = pending.length;
        _locatingDone = 0;
        // Tasks were removed: don't leave the list view on a page that no
        // longer exists.
        if (_currentPage > totalPages) _currentPage = totalPages;
        notifyListeners();
      }

      // Only tasks that are new (or whose address changed) need placing.
      for (final task in pending) {
        final pinned = await _service.locateTask(task);
        if (token != _loadToken) return false;
        _locatingDone++;
        if (pinned != null) {
          _tasks = [..._tasks, pinned];
        } else {
          _unplaceable[task.id] = task.partnerAddress;
        }
        notifyListeners();
      }
      return true;
    }, maxAge: maxAge);
  }

  /// Fully reloads the map: re-checks the server's installed modules, resets all state and loads again.
  void refresh() {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    _loadToken++;
    _gate.invalidate();
    stopNavigation();
    _state = MapLoadState.idle;
    _tasks = [];
    _selectedCluster = null;
    _routePoints = [];
    _routeDistanceMeters = 0;
    _routeDurationSeconds = 0;
    _searchQuery = '';
    _currentPage = 1;
    _userPosition = null;
    _viewMode = MapViewMode.map;
    load();
  }

  /// Index of the home tab currently shown.
  int _activeHomeTab = 0;
  int get activeHomeTab => _activeHomeTab;

  /// Records the active home tab and enables live location only while the Map tab (index 3) is showing.
  void setActiveHomeTab(int index) {
    if (_activeHomeTab == index) return;
    _activeHomeTab = index;
    // Live GPS only while the Map tab (index 3) is showing.
    setLiveTracking(index == 3);
    notifyListeners();
  }

  /// Returns to the first home tab, stops live tracking and reloads the map data.
  void resetTab() {
    if (_activeHomeTab == 0) return;
    _activeHomeTab = 0;
    _liveWanted = false;
    refresh();
    notifyListeners();
  }

  /// Clears all state back to its initial idle values and stops navigation and live tracking.
  void reset() {
    _loadToken++;
    _gate.invalidate();
    _unplaceable.clear();
    _liveWanted = false;
    stopNavigation();
    _state = MapLoadState.idle;
    _tasks = [];
    _selectedCluster = null;
    _routePoints = [];
    _routeDistanceMeters = 0;
    _routeDurationSeconds = 0;
    _searchQuery = '';
    _currentPage = 1;
    _userPosition = null;
    _viewMode = MapViewMode.map;
    _activeHomeTab = 0;
    _pendingJumpTaskId = null;
    notifyListeners();
  }

  /// Task the map should focus on once it is loaded, set by other screens.
  int? _pendingJumpTaskId;
  int? get pendingJumpTaskId => _pendingJumpTaskId;

  /// Requests that the map focus on task [id]; pass null once the request has been handled.
  void setPendingJumpTaskId(int? id) {
    _pendingJumpTaskId = id;
    notifyListeners();
  }
}
