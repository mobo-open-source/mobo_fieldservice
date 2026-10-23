import 'dart:async';
import 'dart:developer';
import 'package:flutter/foundation.dart';
import '../model/task_filter.dart';
import '../model/task_model.dart';
import '../services/task_service.dart';

/// One selectable stage chip. Odoo keeps a separate `project.task.type`
/// record per project, so several ids can share one name; the filter matches
/// on all of them via `stage_id in [ids]`.
class TaskStageOption {
  final String name;
  final List<int> ids;
  const TaskStageOption(this.name, this.ids);
}

class TaskProvider extends ChangeNotifier {
  final TaskService _service;

  TaskProvider({TaskService? service})
      : _service = service ?? TaskService();

  /// The prev/next arrows (`hasMultiplePages: totalPages > 1` in
  /// task_list_screen.dart) are driven entirely off this: with a page of
  /// 20, they only appear once there are more than 20 tasks -- exactly the
  /// "show them above 20, not below" behaviour asked for, with no separate
  /// threshold to keep in sync. The record-count pill itself always shows.
  static const int _pageSize = 20;

  List<TaskModel>   _tasks           = [];
  List<String>      _stages          = [];
  bool              _isLoading       = false;
  String?           _error;
  bool              _hasFetched      = false;
  String            _search          = '';
  String            _selectedStage   = 'All';
  Set<TaskFilterBy> _selectedFilters = {TaskFilterBy.myTasks};
  List<TaskStageOption> _stageOptions = [];
  Set<String>       _selectedStageNames = {};
  TaskGroupBy       _groupBy         = TaskGroupBy.none;
  int               _currentPage     = 1;
  int               _totalCount      = 0;

  bool _warrantyEnabled  = false;
  bool _worksheetEnabled = false;
  bool _fsmSettingsFetched = false;

  // Bumped on every fetchTasks() call so a slower, older request (e.g. for a
  // search term that has since been cleared or changed) can detect it's no
  // longer current and discard its result instead of overwriting newer data.
  int _requestId = 0;

  List<TaskModel>   get tasks           => _tasks;
  List<String>      get stages          => _stages;
  bool              get isLoading       => _isLoading;
  String?           get error           => _error;
  bool              get hasFetched      => _hasFetched;
  String            get search          => _search;
  String            get selectedStage   => _selectedStage;
  Set<TaskFilterBy> get selectedFilters => _selectedFilters;
  List<TaskStageOption> get stageOptions => _stageOptions;
  Set<String>       get selectedStageNames => _selectedStageNames;
  TaskGroupBy       get groupBy         => _groupBy;
  int               get currentPage     => _currentPage;
  int               get totalCount      => _totalCount;
  int               get pageSize        => _pageSize;
  int               get totalPages      => (_totalCount / _pageSize).ceil().clamp(1, 99999);
  bool              get canGoNext       => _currentPage < totalPages;
  bool              get canGoPrev       => _currentPage > 1;
  String get paginationText {
    if (_totalCount == 0) return '0 / 0';
    final from = (_currentPage - 1) * _pageSize + 1;
    final to   = (_currentPage * _pageSize < _totalCount)
        ? _currentPage * _pageSize
        : _totalCount;
    return '$from–$to / $_totalCount';
  }

  bool get hasActiveFilter =>
      _selectedFilters.isNotEmpty ||
      _selectedStageNames.isNotEmpty ||
      _groupBy != TaskGroupBy.none;

  Map<String, List<TaskModel>> get grouped {
    if (_groupBy == TaskGroupBy.none) return {'': _tasks};
    final map = <String, List<TaskModel>>{};
    for (final t in _tasks) {
      (map[_groupKey(t)] ??= []).add(t);
    }
    return map;
  }

  String _groupKey(TaskModel t) {
    switch (_groupBy) {
      case TaskGroupBy.stage:
        return t.stageName.isNotEmpty ? t.stageName : 'No Stage';
      case TaskGroupBy.assignee:
        return t.assigneeName.isNotEmpty ? t.assigneeName : 'Unassigned';
      case TaskGroupBy.project:
        return t.projectName.isNotEmpty ? t.projectName : 'No Project';
      case TaskGroupBy.priority:
        if (t.priority >= 3) return '★★★ High';
        if (t.priority == 2) return '★★  Medium';
        if (t.priority == 1) return '★   Normal';
        return 'No Priority';
      case TaskGroupBy.deadline:
        if (t.deadline.isEmpty) return 'No Deadline';
        final d = DateTime.tryParse(t.deadline);
        if (d == null) return 'No Deadline';
        final now = DateTime.now();
        if (d.isBefore(now)) return 'Overdue';
        final diff = d.difference(now).inDays;
        if (diff == 0) return 'Today';
        if (diff <= 7) return 'This Week';
        if (diff <= 30) return 'This Month';
        return 'Later';
      case TaskGroupBy.none:
        return '';
    }
  }

  Future<void> init() async {
    await Future.wait([fetchStages(), _loadFsmSettings(), fetchTasks()]);
  }

  Future<void> _loadFsmSettings() async {
    if (_fsmSettingsFetched) return;
    final s = await _service.fetchFsmSettings();
    _warrantyEnabled  = s.warrantyEnabled;
    _worksheetEnabled = s.worksheetEnabled;
    _fsmSettingsFetched = true;
  }

  Future<void> fetchStages() async {
    try {
      final result = await _service.fetchStages();
      _stages = ['All', ...result];
      notifyListeners();
    } catch (_) {}
    await fetchStageOptions();
  }

  /// Loads the server's real stages (id + name) for the filter sheet.
  Future<void> fetchStageOptions() async {
    try {
      final rows = await _service.fetchStageObjects();
      final byName = <String, List<int>>{};
      for (final r in rows) {
        final id = (r['id'] as num?)?.toInt();
        final name = r['name']?.toString() ?? '';
        if (id == null || name.isEmpty) continue;
        (byName[name] ??= []).add(id);
      }
      _stageOptions = [
        for (final e in byName.entries) TaskStageOption(e.key, e.value),
      ];
      // Drop selections whose stage no longer exists.
      _selectedStageNames.removeWhere((n) => !byName.containsKey(n));
      notifyListeners();
    } catch (_) {}
  }

  List<int> get _selectedStageIds => [
        for (final o in _stageOptions)
          if (_selectedStageNames.contains(o.name)) ...o.ids,
      ];

  Future<void> fetchTasks() async {
    // Every call gets its own id instead of bailing out when a previous
    // fetch is still in flight. With the old `if (_isLoading) return;`
    // guard, clearing the search box while a search request was still
    // pending silently dropped the "clear" fetch, and the stale, slower
    // search-term fetch would land afterwards and overwrite the list with
    // outdated (still-filtered) results — visible as soon as the screen
    // rebuilt, e.g. after navigating away and back. Now a request only
    // applies its result if it's still the most recent one.
    final myRequestId = ++_requestId;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      if (!_fsmSettingsFetched) await _loadFsmSettings();
      // Snapshot the query so a retry (or a concurrent setFilters) can't
      // mix half-old, half-new parameters.
      final search = _search;
      final stage = _selectedStage;
      final filters = {..._selectedFilters};
      final stageIds = _selectedStageIds;
      final offset = (_currentPage - 1) * _pageSize;
      Future<TaskPageResult> load() => _service.fetchTasksPaged(
        search: search,
        stageFilter: stage,
        filters: filters,
        stageIds: stageIds,
        offset: offset,
        limit: _pageSize,
        includeWarranty:  _warrantyEnabled,
        includeWorksheet: _worksheetEnabled,
      );
      TaskPageResult result;
      try {
        result = await load();
      } catch (_) {
        // One quiet retry for transient failures before showing an error.
        await Future.delayed(const Duration(milliseconds: 700));
        if (myRequestId != _requestId) return;
        result = await load();
      }
      if (myRequestId != _requestId) return;
      // Current page is past the end (e.g. after a filter change/deletion).
      if (result.tasks.isEmpty && result.total > 0 && _currentPage > 1) {
        _currentPage = 1;
        _isLoading = false;
        unawaited(fetchTasks());
        return;
      }
      _tasks      = result.tasks;
      _totalCount = result.total;
      _hasFetched = true;
    } catch (e) {
      if (myRequestId != _requestId) return;
      _error = e.toString();
    } finally {
      if (myRequestId == _requestId) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> setSearch(String v) async {
    _search      = v;
    _currentPage = 1;
    await fetchTasks();
  }

  Future<void> setStage(String stage) async {
    _selectedStage = stage;
    _currentPage   = 1;
    await fetchTasks();
  }

  Future<void> goToPage(int page) async {
    if (page < 1 || page > totalPages) return;
    _currentPage = page;
    await fetchTasks();
  }

  Future<void> nextPage() => goToPage(_currentPage + 1);
  Future<void> prevPage() => goToPage(_currentPage - 1);

  Future<void> setFilters(
    Set<TaskFilterBy> filters, {
    Set<String>? stageNames,
  }) async {
    _selectedFilters = {...filters};
    if (stageNames != null) _selectedStageNames = {...stageNames};
    _currentPage     = 1;
    await fetchTasks();
  }

  /// Adds or removes [TaskFilterBy.myTasks] without touching other filters or groupBy.
  Future<void> toggleMyTasks(bool enable) async {
    if (enable) {
      _selectedFilters.add(TaskFilterBy.myTasks);
    } else {
      _selectedFilters.remove(TaskFilterBy.myTasks);
    }
    _currentPage = 1;
    await fetchTasks();
  }

  void setGroupBy(TaskGroupBy v) {
    _groupBy = v;
    notifyListeners();
  }

  Future<void> clearFilters() async {
    _selectedFilters.clear();
    _selectedStageNames.clear();
    _groupBy     = TaskGroupBy.none;
    _currentPage = 1;
    await fetchTasks();
  }

  void reset() {
    // Invalidate any in-flight fetch so its (old account/company) result
    // can't land after the reset and overwrite the fresh state.
    _requestId++;
    _tasks = [];
    _stages = [];
    _isLoading = false;
    _error = null;
    _hasFetched = false;
    _search = '';
    _selectedStage = 'All';
    _selectedFilters = {TaskFilterBy.myTasks};
    _stageOptions = [];
    _selectedStageNames = {};
    _groupBy = TaskGroupBy.none;
    _currentPage = 1;
    _totalCount = 0;
    _warrantyEnabled = false;
    _worksheetEnabled = false;
    _fsmSettingsFetched = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    _search        = '';
    _selectedStage = 'All';
    _currentPage   = 1;
    await fetchTasks();
  }

  void updateTaskInMemory(TaskModel updatedTask) {
    final index = _tasks.indexWhere((t) => t.id == updatedTask.id);
    if (index != -1) {
      _tasks[index] = updatedTask;
      notifyListeners();
    }
  }

  void removeTaskFromMemory(int taskId) {
    _tasks.removeWhere((t) => t.id == taskId);
    _totalCount = (_totalCount - 1).clamp(0, _totalCount);
    notifyListeners();
  }
}
