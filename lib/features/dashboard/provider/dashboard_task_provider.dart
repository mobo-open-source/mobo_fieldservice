import 'package:flutter/foundation.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../model/dashboard_task_model.dart';
import '../services/dashboard_task_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../tasks/services/task_service.dart';

/// Loads and caches the task lists shown in the dashboard's sub-tabs.
///
/// Each tab's list is cached by index and shown a few at a time ("Show more").
/// Also exposes the Field Service settings (warranty, worksheet) that task screens
/// depend on.
class DashboardTaskProvider extends ChangeNotifier {
  /// Service that fetches the tasks for a tab.
  final DashboardTaskService _service;
  /// Task service used to read the Field Service settings.
  final TaskService _taskService;

  DashboardTaskProvider({
    DashboardTaskService? service,
    TaskService? taskService,
  }) : _service = service ?? DashboardTaskService(),
       _taskService = taskService ?? TaskService();

  /// Labels of the dashboard sub-tabs, in display order; the index into this list identifies a tab.
  static const tabs = [
    'New',
    'Nearby',
    'In Progress',
    'Planned',
    'Done',
    'Assigned',
  ];

  /// Index of the selected sub-tab in [tabs].
  int _tabIndex = 0;
  /// Index of the selected sub-tab in [tabs].
  int get tabIndex => _tabIndex;
  /// Label of the selected sub-tab.
  String get currentTab => tabs[_tabIndex];

  /// Loaded task lists keyed by tab index; a missing key means the tab has not loaded.
  final Map<int, List<DashboardTask>> _cache = {};
  /// Number of tasks currently shown per tab index; defaults to 5.
  final Map<int, int> _visibleCounts = {};
  /// Whether a tab load is in progress.
  bool _isLoading = false;
  /// Message of the last failed load, or null.
  String? _error;

  /// Throttles and de-duplicates background refreshes.
  final SilentRefreshGate _gate = SilentRefreshGate();

  /// Bumped by [reset] / [refresh] / [selectTabAndRefresh] so a background
  /// refresh already in flight can tell a newer load has superseded it and
  /// discard its (older) result instead of overwriting the newer one.
  int _epoch = 0;

  /// This sub-tab's list needs the device's location (and may prompt for the
  /// permission), so it is never fetched unasked in the background.
  static const String _nearbyTab = 'Nearby';

  /// Number of tasks to show for the tab at [index] (5 until "Show more" is used).
  int getVisibleCount(int index) => _visibleCounts[index] ?? 5;

  /// Shows five more tasks for the tab at [index].
  void loadMore(int index) {
    _visibleCounts[index] = getVisibleCount(index) + 5;
    notifyListeners();
  }

  /// Whether the warranty option is enabled in the server's Field Service settings.
  bool _warrantyEnabled = false;
  /// Whether worksheets are enabled in the server's Field Service settings.
  bool _worksheetEnabled = false;
  /// Whether the Field Service settings have already been read.
  bool _fsmSettingsFetched = false;

  /// Whether the warranty option is enabled on the server.
  bool get warrantyEnabled => _warrantyEnabled;
  /// Whether worksheets are enabled on the server.
  bool get worksheetEnabled => _worksheetEnabled;

  /// Tasks of the selected tab; empty until loaded.
  List<DashboardTask> get tasks => _cache[_tabIndex] ?? [];
  /// Whether a tab load is in progress.
  bool get isLoading => _isLoading;
  /// Message of the last failed load, or null.
  String? get error => _error;

  /// Fetches the FSM settings from the server.
  Future<void> _loadFsmSettings() async {
    if (_fsmSettingsFetched) return;
    final s = await _taskService.fetchFsmSettings();
    _warrantyEnabled = s.warrantyEnabled;
    _worksheetEnabled = s.worksheetEnabled;
    _fsmSettingsFetched = true;
  }

  /// Selects the tab at [index] and loads it if it is not cached yet.
  Future<void> selectTab(int index) async {
    if (_tabIndex == index) return;
    _tabIndex = index;
    notifyListeners();
    if (!_cache.containsKey(index)) {
      await _load(index);
    }
  }

  /// First load — shows full shimmer skeleton. No-op if already loaded.
  Future<void> init() async {
    if (_cache.containsKey(0) && _fsmSettingsFetched) return;
    await Future.wait([_loadFsmSettings(), _load(0)]);
  }

  /// Resets state so the next init() triggers a fresh load with shimmer.
  void reset() {
    _epoch++;
    _gate.invalidate();
    _tabIndex = 0;
    _cache.clear();
    _visibleCounts.clear();
    _isLoading = false;
    _error = null;
    _warrantyEnabled = false;
    _worksheetEnabled = false;
    _fsmSettingsFetched = false;
    notifyListeners();
  }

  /// Pull-to-refresh: re-checks the server's modules, clears the cache and
  /// reloads the current tab from its first page.
  Future<void> refresh() async {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    _epoch++;
    _cache.clear();
    _visibleCounts[_tabIndex] = 5;
    await _load(_tabIndex);
  }

  /// Selects the given tab and clears the cache.
  Future<void> selectTabAndRefresh(int index) async {
    _epoch++;
    _tabIndex = index;
    _cache.clear();
    _visibleCounts.clear();
    notifyListeners();
    await _load(index);
  }

  /// Quietly brings the list the user is looking at up to date, so tasks
  /// created, moved or reassigned in Odoo show up when they come back to the
  /// Dashboard without a pull-to-refresh.
  ///
  /// The visible sub-tab is replaced in place (no shimmer, "Show more" state
  /// kept) and only rebuilds if something actually changed. The other
  /// sub-tabs' cached lists are just as old, so they are dropped and load
  /// fresh the next time they're selected. A failed request leaves what's on
  /// screen alone.
  Future<void> refreshIfStale({
    Duration maxAge = SilentRefreshGate.defaultMaxAge,
  }) async {
    if (_isLoading) return;
    final index = _tabIndex;

    // The visible list never loaded (a failed load isn't cached, so it is
    // simply absent): try it again now, with the normal loading state.
    if (!_cache.containsKey(index)) {
      if (_error != null) await _load(index);
      return;
    }

    if (tabs[index] == _nearbyTab) {
      _dropOtherTabs(keep: index);
      return;
    }

    await _gate.run(() async {
      final epoch = _epoch;
      final fresh = await _service.fetchByTab(tabs[index]);
      if (epoch != _epoch) return false;

      _dropOtherTabs(keep: index);
      final before = _cache[index];
      _cache[index] = fresh;
      if (before == null || !DashboardTask.sameList(before, fresh)) {
        notifyListeners();
      }
      return true;
    }, maxAge: maxAge);
  }

  /// Forgets every cached sub-tab except [keep] and the one on screen.
  void _dropOtherTabs({required int keep}) =>
      _cache.removeWhere((k, _) => k != keep && k != _tabIndex);

  /// Loads tasks for the given tab index.
  Future<void> _load(int index) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _cache[index] = await _service.fetchByTab(tabs[index]);
      _gate.markFresh();
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
