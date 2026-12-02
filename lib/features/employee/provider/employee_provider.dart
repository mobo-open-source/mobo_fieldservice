
import 'package:flutter/foundation.dart';
import '../../../core/exceptions/odoo_error_mapper.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../model/employee_filter.dart';
import '../model/employee_model.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../service/employee_service.dart';

/// Holds the state of the assignee list: current page, search, filters, grouping and loading status.
///
/// Protects against out-of-order responses and supports silent background
/// refreshes through [refreshIfStale].
class AssigneeProvider extends ChangeNotifier {
  final AssigneeService _service;

  AssigneeProvider({AssigneeService? service})
      : _service = service ?? AssigneeService();

  /// See TaskProvider's identical constant for why 20 -- the prev/next
  /// arrows only appear once totalPages > 1, so this is what makes them
  /// show exactly above 20 records and stay hidden at or below (the
  /// record-count pill itself always shows).
  static const int _pageSize = 20;

  /// Assignees on the current page.
  List<AssigneeModel> _assignees = [];
  bool _isLoading = false;
  String? _error;
  /// Whether a load has completed successfully since the last [reset].
  bool _hasFetched = false;
  String _search = '';
  Set<AssigneeFilterBy> _filters = {};
  AssigneeGroupBy _groupBy = AssigneeGroupBy.none;
  int _currentPage = 1;
  /// Total number of assignees matching the search and filters (all pages).
  int _totalCount = 0;
  /// Id of the latest fetch; results of older fetches are discarded.
  int _requestId = 0;
  /// Throttles background refreshes so they only run when the data is stale.
  final SilentRefreshGate _gate = SilentRefreshGate();

  List<AssigneeModel> get assignees => _assignees;
  bool get isLoading => _isLoading;
  /// Readable message for the last failed load, or null.
  String? get error => _error;
  /// Whether the first load has succeeded.
  bool get hasFetched => _hasFetched;
  String get search => _search;
  Set<AssigneeFilterBy> get filters => _filters;
  AssigneeGroupBy get groupBy => _groupBy;
  int get currentPage => _currentPage;
  int get totalCount => _totalCount;
  int get pageSize => _pageSize;
  /// Number of pages for [totalCount] at [pageSize] (at least 1).
  int get totalPages => (_totalCount / _pageSize).ceil().clamp(1, 99999);
  /// Whether a later page exists.
  bool get canGoNext => _currentPage < totalPages;
  /// Whether an earlier page exists.
  bool get canGoPrev => _currentPage > 1;
  /// Whether any filter or grouping is applied.
  bool get hasActiveFilter =>
      _filters.isNotEmpty || _groupBy != AssigneeGroupBy.none;

  /// Range label such as `1–20 / 45`, or `0 / 0` when empty.
  String get paginationText {
    if (_totalCount == 0) return '0 / 0';
    final from = (_currentPage - 1) * _pageSize + 1;
    final to = (_currentPage * _pageSize < _totalCount)
        ? _currentPage * _pageSize
        : _totalCount;
    return '$from–$to / $_totalCount';
  }

  /// The current page split into groups by the chosen grouping.
  ///
  /// Without grouping there is a single group with an empty key. Assignees missing
  /// the grouped value fall under a "No ..." group.
  Map<String, List<AssigneeModel>> get grouped {
    if (_groupBy == AssigneeGroupBy.none) return {'': _assignees};
    final map = <String, List<AssigneeModel>>{};
    for (final a in _assignees) {
      (map[_groupKey(a)] ??= []).add(a);
    }
    return map;
  }

  /// Returns the group title for [a] under the current grouping.
  String _groupKey(AssigneeModel a) {
    switch (_groupBy) {
      case AssigneeGroupBy.department:
        return a.department.isNotEmpty ? a.department : 'No Department';
      case AssigneeGroupBy.jobTitle:
        return a.jobTitle.isNotEmpty ? a.jobTitle : 'No Job Title';
      case AssigneeGroupBy.manager:
        return a.manager.isNotEmpty ? a.manager : 'No Manager';
      case AssigneeGroupBy.none:
        return '';
    }
  }

  /// Loads the current page with the loading state shown.
  Future<void> fetchAssignees() => _fetch();

  /// Re-reads the current page in the background so assignees added, renamed
  /// or removed in Odoo show up when the user comes back to this tab, without
  /// a pull-to-refresh.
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

  /// [silent] is the background refresh: no loading state, no error, and a
  /// failure keeps the list as it was. Returns whether the list was brought
  /// up to date.
  Future<bool> _fetch({bool silent = false}) async {
    // Give every call its own id instead of bailing out while a previous
    // fetch is still in flight — otherwise clearing the search box while a
    // search request is pending drops the "clear" fetch, and the slower,
    // stale search-term fetch lands afterwards and overwrites the list with
    // outdated results. Only the most recent request's result is applied.
    // (A user action during a silent refresh bumps this too, which is what
    // discards the silent result.)
    final myRequestId = ++_requestId;
    var applied = false;
    if (!silent) {
      _isLoading = true;
      _error = null;
      notifyListeners();
    }
    try {
      // Search/filters are snapshotted so a change made mid-flight can't mix
      // old and new parameters between the two reads below.
      final search = _search;
      final filters = {..._filters};
      var page = _currentPage;
      Future<AssigneePageResult> read(int p) => _service.fetchAssigneesPaged(
        search: search,
        filters: filters,
        offset: (p - 1) * _pageSize,
        limit: _pageSize,
      );

      var result = await read(page);
      if (myRequestId != _requestId) return false;

      // Records were removed elsewhere and the page the user is on no longer
      // exists: step back to the last real page rather than show an empty
      // list that still claims `total` records. The page number is only
      // committed once this read succeeds, so a failure keeps page and list
      // on screen consistent.
      if (silent && result.assignees.isEmpty && result.total > 0 && page > 1) {
        page = (result.total / _pageSize).ceil().clamp(1, 99999);
        result = await read(page);
        if (myRequestId != _requestId) return false;
      }

      _currentPage = page;
      _assignees = result.assignees;
      _totalCount = result.total;
      _hasFetched = true;
      _error = null;
      _gate.markFresh();
      applied = true;
      return true;
    } catch (e) {
      if (myRequestId != _requestId) return false;
      // Readable, and naming a missing module / the company problem.
      if (!silent) _error = OdooErrorMapper.toUserMessage(e);
      return false;
    } finally {
      if (myRequestId == _requestId) {
        if (!silent) _isLoading = false;
        if (!silent || applied) notifyListeners();
      }
    }
  }

  /// Sets the search text, returns to page 1 and reloads.
  Future<void> setSearch(String v) async {
    _search = v;
    _currentPage = 1;
    await fetchAssignees();
  }

  /// Replaces the active filters, returns to page 1 and reloads.
  Future<void> setFilters(Set<AssigneeFilterBy> f) async {
    _filters = {...f};
    _currentPage = 1;
    await fetchAssignees();
  }

  /// Changes the grouping of the loaded page; no reload is needed.
  void setGroupBy(AssigneeGroupBy g) {
    _groupBy = g;
    notifyListeners();
  }

  /// Clears filters and grouping, returns to page 1 and reloads.
  Future<void> clearFilters() async {
    _filters.clear();
    _groupBy = AssigneeGroupBy.none;
    _currentPage = 1;
    await fetchAssignees();
  }

  /// Loads page [page]; ignored when it is out of range.
  Future<void> goToPage(int page) async {
    if (page < 1 || page > totalPages) return;
    _currentPage = page;
    await fetchAssignees();
  }

  /// Loads the next page.
  Future<void> nextPage() => goToPage(_currentPage + 1);
  /// Loads the previous page.
  Future<void> prevPage() => goToPage(_currentPage - 1);

  /// Clears all state, for example on a company or account switch.
  ///
  /// Any fetch still in flight is invalidated so its result cannot refill the list.
  void reset() {
    // Invalidate any in-flight fetch so a result for the previous
    // company/account can't land after the reset and refill the list.
    _requestId++;
    _gate.invalidate();
    _assignees = [];
    _isLoading = false;
    _error = null;
    _hasFetched = false;
    _search = '';
    _filters = {};
    _groupBy = AssigneeGroupBy.none;
    _currentPage = 1;
    _totalCount = 0;
    notifyListeners();
  }

  /// Pull-to-refresh: re-checks the server's modules, clears the search and reloads from page 1.
  Future<void> refresh() async {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    _search = '';
    _currentPage = 1;
    await fetchAssignees();
  }
}
