import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../model/task_filter.dart';
import '../model/task_model.dart';
import '../model/task_view_mode.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../services/task_service.dart';

/// One selectable stage chip. Odoo keeps a separate `project.task.type`
/// record per project, so several ids can share one name; the filter matches
/// on all of them via `stage_id in [ids]`.
class TaskStageOption {
  /// The chip's label.
  final String name;
  /// Ids of every `project.task.type` record sharing this chip's name.
  final List<int> ids;

  /// Every spelling of the stage this option stands for ("new", "New").
  final List<String> names;
  /// Creates an option; [names] defaults to empty when not supplied.
  const TaskStageOption(this.name, this.ids, [List<String>? names])
    : names = names ?? const [];

  /// Stages that differ only in capitals or spaces ("new" / "New") read as
  /// one stage: one chip that filters on all of them, labelled with the
  /// capitalised spelling. Keeps the stages' order (by sequence).
  static List<TaskStageOption> fromRows(List<Map<String, dynamic>> rows) {
    final byKey = <String, ({List<String> names, List<int> ids})>{};
    for (final r in rows) {
      final id = (r['id'] as num?)?.toInt();
      final name = (r['name']?.toString() ?? '').trim();
      if (id == null || name.isEmpty) continue;
      final group = byKey[name.toLowerCase()] ??= (names: [], ids: []);
      if (!group.ids.contains(id)) group.ids.add(id);
      if (!group.names.contains(name)) group.names.add(name);
    }
    String label(List<String> names) => names.firstWhere(
      (n) => n[0] != n[0].toLowerCase(),
      orElse: () => names.first,
    );
    return [
      for (final g in byKey.values)
        TaskStageOption(label(g.names), g.ids, g.names),
    ];
  }
}

/// Owns the Task tab state: the task list or kanban board, search, stage and
/// filter selection, group-by, pagination and assignee photos.
///
/// All reads go through [TaskService]; every user action that changes the query
/// re-fetches from Odoo and notifies listeners.
class TaskProvider extends ChangeNotifier {
  /// Data source for tasks, stages, FSM settings and user photos.
  final TaskService _service;

  /// [initialViewMode] is how the Task tab first opens. The provider itself
  /// stays on the paged list (what it always was); the app opens on Kanban --
  /// Odoo's own default for Field Service -- by passing it in main.dart.
  TaskProvider({
    TaskService? service,
    TaskViewMode initialViewMode = TaskViewMode.list,
  })  : _service = service ?? TaskService(),
        _viewMode = initialViewMode;

  /// The prev/next arrows (`hasMultiplePages: totalPages > 1` in
  /// task_list_screen.dart) are driven entirely off this: with a page of
  /// 20, they only appear once there are more than 20 tasks -- exactly the
  /// "show them above 20, not below" behaviour asked for, with no separate
  /// threshold to keep in sync. The record-count pill itself always shows.
  static const int _pageSize = 20;

  /// The board shows every matching task at once -- a kanban has no pages,
  /// and a column that stopped at task 20 would lie about its count -- so it
  /// loads this many in one request instead. Beyond it the board says so
  /// (see [isBoardTruncated]) and the user narrows with search / filters.
  static const int kanbanLimit = 300;

  /// Sort for the board's request; see [TaskService.fetchTasksPaged].
  static const String _kanbanOrder = 'planned_date_begin desc, id desc';

  /// Tasks currently shown (one page, or the whole capped result on the board).
  List<TaskModel>   _tasks           = [];
  /// Stage names for the stage tabs, with `All` first.
  List<String>      _stages          = [];
  /// True while a non-silent fetch is in flight.
  bool              _isLoading       = false;
  /// Message of the last failed non-silent fetch, or null.
  String?           _error;
  /// Whether a load has succeeded since the last [reset].
  bool              _hasFetched      = false;
  /// Current search text (empty for none).
  String            _search          = '';
  /// Name of the selected stage tab; `All` means no stage restriction.
  String            _selectedStage   = 'All';
  /// Active quick filters; "My Tasks" is on by default.
  Set<TaskFilterBy> _selectedFilters = {TaskFilterBy.myTasks};
  /// Stage chips offered by the filter sheet.
  List<TaskStageOption> _stageOptions = [];
  /// Labels of the stage chips picked in the filter sheet.
  Set<String>       _selectedStageNames = {};
  /// Active grouping of the list ([TaskGroupBy.none] for a flat list).
  TaskGroupBy       _groupBy         = TaskGroupBy.none;
  /// Current page, starting at 1 (list view only).
  int               _currentPage     = 1;
  /// Number of tasks on the server matching the current query.
  int               _totalCount      = 0;
  /// Whether the tab shows the kanban board or the paged list.
  TaskViewMode      _viewMode;

  /// Whether the server's FSM warranty field exists and should be requested.
  bool _warrantyEnabled  = false;
  /// Whether the server's FSM worksheet fields exist and should be requested.
  bool _worksheetEnabled = false;
  /// Whether [_loadFsmSettings] has already run for the current account.
  bool _fsmSettingsFetched = false;

  /// Bumped on every fetchTasks() call so a slower, older request (e.g. for a
  /// search term that has since been cleared or changed) can detect it's no
  /// longer current and discard its result instead of overwriting newer data.
  int _requestId = 0;
  /// Throttles background refreshes triggered by [refreshIfStale].
  final SilentRefreshGate _gate = SilentRefreshGate();

  /// Tasks currently loaded (see [grouped] for the grouped view).
  List<TaskModel>   get tasks           => _tasks;
  /// Stage names for the stage tabs, with `All` first.
  List<String>      get stages          => _stages;
  bool              get isLoading       => _isLoading;
  String?           get error           => _error;
  bool              get hasFetched      => _hasFetched;
  String            get search          => _search;
  /// The selected stage tab name; `All` for none.
  String            get selectedStage   => _selectedStage;
  /// The active quick filters.
  Set<TaskFilterBy> get selectedFilters => _selectedFilters;
  /// Stage chips available in the filter sheet.
  List<TaskStageOption> get stageOptions => _stageOptions;
  /// Labels of the stage chips currently selected.
  Set<String>       get selectedStageNames => _selectedStageNames;
  TaskGroupBy       get groupBy         => _groupBy;
  int               get currentPage     => _currentPage;
  /// Number of server-side tasks matching the current query.
  int               get totalCount      => _totalCount;
  int               get pageSize        => _pageSize;
  TaskViewMode      get viewMode        => _viewMode;
  bool              get isKanban        => _viewMode == TaskViewMode.kanban;

  /// The board holds everything in one go, so it is always a single "page".
  int               get totalPages      => isKanban
      ? 1
      : (_totalCount / _pageSize).ceil().clamp(1, 99999);
  bool              get canGoNext       => _currentPage < totalPages;
  bool              get canGoPrev       => _currentPage > 1;

  /// The server has more matching tasks than the board loaded.
  bool get isBoardTruncated => isKanban && _totalCount > _tasks.length;

  /// Text for the record-count pill, e.g. `1–20 / 57`.
  ///
  /// When grouped it counts groups instead of tasks; the board counts the loaded tasks.
  String get paginationText {
    if (_groupBy != TaskGroupBy.none) {
      final n = grouped.length;
      return n == 0 ? '0 / 0' : '1–$n / $n';
    }
    if (_totalCount == 0) return '0 / 0';
    if (isKanban) return '1–${_tasks.length} / $_totalCount';
    final from = (_currentPage - 1) * _pageSize + 1;
    final to   = (_currentPage * _pageSize < _totalCount)
        ? _currentPage * _pageSize
        : _totalCount;
    return '$from–$to / $_totalCount';
  }

  /// Whether any quick filter, stage chip or group-by is active.
  bool get hasActiveFilter =>
      _selectedFilters.isNotEmpty ||
      _selectedStageNames.isNotEmpty ||
      _groupBy != TaskGroupBy.none;

  /// The loaded tasks bucketed by the active group-by, in first-seen order.
  ///
  /// Without group-by it returns a single group keyed by an empty string.
  Map<String, List<TaskModel>> get grouped {
    if (_groupBy == TaskGroupBy.none) return {'': _tasks};
    final map = <String, List<TaskModel>>{};
    for (final t in _tasks) {
      (map[_groupKey(t)] ??= []).add(t);
    }
    return map;
  }

  /// Returns the group title for [t] under the current group-by.
  ///
  /// Deadlines are bucketed relative to now (Overdue, Today, This Week, This Month, Later).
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

  /// Loads stages, FSM settings and the first page of tasks in parallel.
  Future<void> init() async {
    await Future.wait([fetchStages(), _loadFsmSettings(), fetchTasks()]);
  }

  /// Reads which optional FSM features (warranty, worksheet) the server has, once per account.
  Future<void> _loadFsmSettings() async {
    if (_fsmSettingsFetched) return;
    final s = await _service.fetchFsmSettings();
    _warrantyEnabled  = s.warrantyEnabled;
    _worksheetEnabled = s.worksheetEnabled;
    _fsmSettingsFetched = true;
  }

  /// Loads the stage names for the stage tabs, then the stage chips.
  ///
  /// Failures are ignored; the tabs simply stay empty.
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
      _stageOptions = TaskStageOption.fromRows(rows);
      // Drop selections whose stage no longer exists.
      _selectedStageNames.removeWhere(
        (n) => !_stageOptions.any((o) => o.name == n),
      );
      notifyListeners();
    } catch (_) {}
  }

  /// Ids of all stages behind the selected chips (a chip can cover several stages).
  List<int> get _selectedStageIds => [
        for (final o in _stageOptions)
          if (_selectedStageNames.contains(o.name)) ...o.ids,
      ];

  /// Fetches tasks for the current query, showing the loading state.
  Future<void> fetchTasks() => _fetch();

  /// Re-reads the current page in the background so tasks created, edited or
  /// reassigned in Odoo show up when the user returns to the app on this tab
  /// (selecting the tab already re-fetches, see HomeScaffold.onTabSelected).
  ///
  /// Keeps the list on screen (no shimmer), keeps the user's page / search /
  /// filters, and leaves the list alone if the request fails. A no-op until
  /// the first load has finished -- that one belongs to the screen.
  Future<void> refreshIfStale({
    Duration maxAge = SilentRefreshGate.defaultMaxAge,
  }) async {
    if (_isLoading) return;
    // The first load failed (at start-up before the session or company was
    // ready, a dropped request...): coming to the tab tries it again, with
    // the normal loading state. It used to wait for a load that had already
    // succeeded, so the screen stayed empty until pull-to-refresh or a
    // restart.
    if (!_hasFetched) {
      if (_error != null) await _fetch();
      return;
    }
    await _gate.run(() => _fetch(silent: true), maxAge: maxAge);
  }

  /// [silent] is the background refresh: no loading state, no error, no
  /// retry (the next trigger is the retry), and a failure keeps the list as
  /// it was. Returns whether the list was brought up to date.
  Future<bool> _fetch({bool silent = false}) async {
    // Every call gets its own id instead of bailing out when a previous
    // fetch is still in flight. With the old `if (_isLoading) return;`
    // guard, clearing the search box while a search request was still
    // pending silently dropped the "clear" fetch, and the stale, slower
    // search-term fetch would land afterwards and overwrite the list with
    // outdated (still-filtered) results — visible as soon as the screen
    // rebuilt, e.g. after navigating away and back. Now a request only
    // applies its result if it's still the most recent one. (A user action
    // during a silent refresh bumps this too, which discards the silent
    // result.)
    final myRequestId = ++_requestId;
    var applied = false;
    if (!silent) {
      _isLoading = true;
      _error = null;
      notifyListeners();
    }
    try {
      if (!_fsmSettingsFetched) await _loadFsmSettings();
      // Snapshot the query so a retry (or a concurrent setFilters) can't
      // mix half-old, half-new parameters.
      final search = _search;
      final stage = _selectedStage;
      final filters = {..._selectedFilters};
      final stageIds = _selectedStageIds;
      // The board takes the whole (capped) result in one request; the list
      // takes one page. Same filters, same domain, same Odoo-version
      // handling in the service either way.
      // When group-by is active, fetch all records in one go so every group
      // contains all its tasks — a 20-record page would split a group whose
      // tasks span page boundaries.
      final board = isKanban;
      final grouped = _groupBy != TaskGroupBy.none;
      final offset = (board || grouped) ? 0 : (_currentPage - 1) * _pageSize;
      final limit  = board   ? kanbanLimit
                   : grouped ? 10000
                              : _pageSize;
      Future<TaskPageResult> load() => _service.fetchTasksPaged(
        search: search,
        stageFilter: stage,
        filters: filters,
        stageIds: stageIds,
        offset: offset,
        limit: limit,
        includeWarranty:  _warrantyEnabled,
        includeWorksheet: _worksheetEnabled,
        order: board ? _kanbanOrder : TaskService.listOrder,
      );
      TaskPageResult result;
      try {
        result = await load();
      } catch (_) {
        // A background refresh doesn't retry: the next trigger is the retry.
        if (silent) rethrow;
        // One quiet retry for transient failures before showing an error.
        await Future.delayed(const Duration(milliseconds: 700));
        if (myRequestId != _requestId) return false;
        result = await load();
      }
      if (myRequestId != _requestId) return false;
      // Current page is past the end (e.g. after a filter change/deletion,
      // or records removed in Odoo while a background refresh was running):
      // recover with a normal load of page 1.
      if (!board &&
          result.tasks.isEmpty &&
          result.total > 0 &&
          _currentPage > 1) {
        _currentPage = 1;
        _isLoading = false;
        unawaited(fetchTasks());
        return false;
      }
      _tasks      = result.tasks;
      _totalCount = result.total;
      _hasFetched = true;
      _error      = null;
      _gate.markFresh();
      applied = true;
      // The board's cards show who the task is assigned to, with their
      // profile photos; the list doesn't, so it doesn't pay for them.
      if (board) unawaited(_loadAvatarsFor(result.tasks));
      return true;
    } catch (e) {
      if (myRequestId != _requestId) return false;
      if (!silent) _error = e.toString();
      return false;
    } finally {
      if (myRequestId == _requestId) {
        if (!silent) _isLoading = false;
        if (!silent || applied) notifyListeners();
      }
    }
  }

  /// Switches between the Kanban board and the list.
  ///
  /// The two hold different slices of the same query -- the whole (capped)
  /// result versus one page -- so the data for the other view isn't reusable
  /// and it is loaded afresh, with the normal loading state (the same as the
  /// CRM app does when its view changes). Filters, search and group-by carry
  /// over untouched.
  Future<void> setViewMode(TaskViewMode mode) async {
    if (_viewMode == mode) return;
    _viewMode    = mode;
    _currentPage = 1;
    await fetchTasks();
  }

  /// Applies search text [v] and reloads from page 1.
  Future<void> setSearch(String v) async {
    _search      = v;
    _currentPage = 1;
    await fetchTasks();
  }

  /// Selects the stage tab [stage] and reloads from page 1.
  Future<void> setStage(String stage) async {
    _selectedStage = stage;
    _currentPage   = 1;
    await fetchTasks();
  }

  /// Loads page [page]; ignored when it is outside the valid range.
  Future<void> goToPage(int page) async {
    if (page < 1 || page > totalPages) return;
    _currentPage = page;
    await fetchTasks();
  }

  /// Loads the next page.
  Future<void> nextPage() => goToPage(_currentPage + 1);
  /// Loads the previous page.
  Future<void> prevPage() => goToPage(_currentPage - 1);

  /// Replaces the quick filters with [filters] and the stage chips with [stageNames],
  /// then reloads from page 1.
  Future<void> setFilters(
    Set<TaskFilterBy> filters, {
    Set<String>? stageNames,
  }) async {
    _selectedFilters = {...filters};
    // Callers that don't pass stage names (the dashboard tiles, the Task tab
    // reset) are choosing a fresh filter set: a stage picked earlier must not
    // silently keep narrowing the list.
    _selectedStageNames = {...?stageNames};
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

  /// Changes the grouping and reloads; grouping needs the full result, not one page.
  Future<void> setGroupBy(TaskGroupBy v) async {
    if (_groupBy == v) return;
    _groupBy = v;
    _currentPage = 1;
    notifyListeners();
    await fetchTasks();
  }

  /// Clears quick filters, stage chips and group-by, then reloads from page 1.
  Future<void> clearFilters() async {
    _selectedFilters.clear();
    _selectedStageNames.clear();
    _groupBy     = TaskGroupBy.none;
    _currentPage = 1;
    await fetchTasks();
  }

  /// Returns the provider to its initial state, e.g. on account or company switch.
  ///
  /// Also discards any in-flight request and cached photos.
  void reset() {
    // Invalidate any in-flight fetch so its (old account/company) result
    // can't land after the reset and overwrite the fresh state.
    _requestId++;
    _gate.invalidate();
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
    // Photos belong to the old account/server: user ids mean different
    // people elsewhere, so none may carry over.
    _avatarEpoch++;
    _avatarPhotos.clear();
    _avatarsAsked.clear();
    notifyListeners();
  }

  /// Pull-to-refresh: clears the search and stage tab, returns to page 1 and reloads.
  ///
  /// The selected filters and group-by are kept.
  Future<void> refresh() async {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    _search        = '';
    _selectedStage = 'All';
    _currentPage   = 1;
    // A pull-to-refresh is also the way to pick up a changed profile photo:
    // forget what was already looked up (the photos on screen stay until the
    // new ones arrive).
    _avatarsAsked.clear();
    await fetchTasks();
  }

  // ── Assignee profile photos (kanban cards) ────────────────────────────────

  /// `res.users` id -> profile photo, for users that have one.
  final Map<int, Uint8List> _avatarPhotos = {};

  /// Users already looked up this session, found or not -- so a user with no
  /// photo isn't asked for again on every reload.
  final Set<int> _avatarsAsked = {};

  /// Bumped by [reset] so a lookup in flight for the old account is dropped.
  int _avatarEpoch = 0;

  /// The profile photo of user [userId], or null while it's unknown / there
  /// is none (the card then shows initials).
  Uint8List? avatarOf(int userId) => _avatarPhotos[userId];

  /// Fetches the photos of everyone assigned on [tasks] that haven't been
  /// looked up yet, in one request, and tells the cards when they land.
  ///
  /// Best effort and never loud: a failure just leaves initials on the cards,
  /// and the same users are asked for again on the next load.
  Future<void> _loadAvatarsFor(List<TaskModel> tasks) async {
    final wanted = <int>{
      for (final t in tasks) ...t.assigneeIds,
    }.where((id) => !_avatarsAsked.contains(id)).toList();
    if (wanted.isEmpty) return;

    _avatarsAsked.addAll(wanted);
    final epoch = _avatarEpoch;
    try {
      final found = await _service.fetchUserAvatars(wanted);
      if (epoch != _avatarEpoch) return;
      if (found.isEmpty) return;
      _avatarPhotos.addAll(found);
      notifyListeners();
    } catch (_) {
      // Couldn't ask (offline, server hiccup): let the next load try again.
      if (epoch == _avatarEpoch) _avatarsAsked.removeAll(wanted);
    }
  }

  /// Replaces the task with the same id in the loaded list, if present, without a request.
  void updateTaskInMemory(TaskModel updatedTask) {
    final index = _tasks.indexWhere((t) => t.id == updatedTask.id);
    if (index != -1) {
      _tasks[index] = updatedTask;
      notifyListeners();
    }
  }

  /// Removes task [taskId] from the loaded list and decrements the total, without a request.
  void removeTaskFromMemory(int taskId) {
    _tasks.removeWhere((t) => t.id == taskId);
    _totalCount = (_totalCount - 1).clamp(0, _totalCount);
    notifyListeners();
  }
}
