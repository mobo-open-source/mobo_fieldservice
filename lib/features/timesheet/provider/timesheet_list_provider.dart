import 'package:flutter/foundation.dart';

import '../../../core/exceptions/odoo_error_mapper.dart';

import '../../../core/services/timesheet_availability_service.dart';
import '../model/timesheet_entry_model.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../services/timesheet_list_service.dart';

/// State holder for the Timesheet list tab.
///
/// Owns the current page of [TimesheetEntry] items, search text, date filter,
/// group-by, pagination and loading / error / module-unavailable flags, and
/// loads them through [TimesheetListService]. It lives for the whole session.
class TimesheetListProvider extends ChangeNotifier {
  /// Backend used to fetch timesheet lines.
  final TimesheetListService _service;

  /// Creates the provider; [service] can be injected (e.g. in tests).
  TimesheetListProvider({TimesheetListService? service})
      : _service = service ?? TimesheetListService();

  /// ── State ──────────────────────────────────────────────────────────────────
  ///
  /// Entries currently on screen (one page, or all records when grouped).
  List<TimesheetEntry> _entries = [];
  /// Whether a non-silent load is in progress.
  bool _isLoading = false;
  /// User-readable message of the last failed load, or null.
  String? _error;
  /// Whether at least one load has completed successfully.
  bool _hasFetched = false;
  /// True when the Timesheet module isn't installed (or, on Odoo 20
  /// Planning, no Field Service project is configured) -- shown as its own
  /// explanatory state instead of the generic error/empty-list ones.
  bool _moduleUnavailable = false;

  /// Current 1-based page number.
  int _currentPage = 1;
  /// Total number of records matching the search and filter on the server.
  int _totalCount = 0;

  /// Current search text (matches task or description).
  String _search = '';
  /// Currently selected date-range filter.
  TimesheetDateFilter _dateFilter = TimesheetDateFilter.all;
  /// Currently selected grouping.
  TimesheetGroupBy _groupBy = TimesheetGroupBy.none;
  /// Counter used to discard results of superseded requests.
  int _requestId = 0;

  /// When the list on screen last matched the server. Drives
  /// [refreshIfStale].
  DateTime? _lastLoadedAt;
  /// Whether a background refresh is running, to avoid overlapping ones.
  bool _isRefreshingSilently = false;

  /// ── Getters ────────────────────────────────────────────────────────────────
  ///
  /// Entries currently loaded (a single page, or all records when grouped).
  List<TimesheetEntry> get entries => _entries;
  /// Whether a non-silent load is in progress.
  bool get isLoading => _isLoading;
  /// User-readable error of the last failed load, or null.
  String? get error => _error;
  /// Whether the Timesheet module is unavailable for this account.
  bool get moduleUnavailable => _moduleUnavailable;
  /// Whether the first load has completed.
  bool get hasFetched => _hasFetched;
  /// Current 1-based page number.
  int get currentPage => _currentPage;
  /// Total number of matching records on the server.
  int get totalCount => _totalCount;
  /// Current search text.
  String get search => _search;
  /// Currently selected date filter.
  TimesheetDateFilter get dateFilter => _dateFilter;
  /// Currently selected grouping.
  TimesheetGroupBy get groupBy => _groupBy;

  /// Number of pages for [totalCount] records (at least 1).
  int get totalPages => totalPagesFor(_totalCount);
  /// Whether a previous page exists.
  bool get canGoPrev => _currentPage > 1;
  /// Whether a next page exists.
  bool get canGoNext => _currentPage < totalPages;

  /// Text for the pagination pill, e.g. `1–20 / 45`.
  ///
  /// When grouped it counts groups instead, and `0` is returned when empty.
  String get paginationText {
    if (_groupBy != TimesheetGroupBy.none) {
      final n = grouped.length;
      return n == 0 ? '0' : '1–$n / $n';
    }
    if (_totalCount == 0) return '0';
    final start = (_currentPage - 1) * TimesheetListService.pageSize + 1;
    final end = (start + _entries.length - 1).clamp(start, _totalCount);
    return '$start–$end / $_totalCount';
  }

  /// Whether a date filter other than "All" is selected.
  bool get hasActiveFilter => _dateFilter != TimesheetDateFilter.all;

  /// Grouped entries map — only populated when groupBy != none.
  /// Keys are sorted by group label (date-based groups are sorted chronologically).
  Map<String, List<TimesheetEntry>> get grouped {
    if (_groupBy == TimesheetGroupBy.none) return {};
    final map = <String, List<TimesheetEntry>>{};
    for (final e in _entries) {
      final key = e.groupKey(_groupBy);
      (map[key] ??= []).add(e);
    }
    // The web lists the "None" task group first.
    final none = map[TimesheetEntry.noTaskGroup];
    if (_groupBy == TimesheetGroupBy.task && none != null) {
      return {
        TimesheetEntry.noTaskGroup: none,
        for (final e in map.entries)
          if (e.key != TimesheetEntry.noTaskGroup) e.key: e.value,
      };
    }
    return map;
  }

  /// Sum of the hours of the entries currently loaded.
  double get totalHours =>
      _entries.fold(0.0, (sum, e) => sum + e.hours);

  /// ── Init ───────────────────────────────────────────────────────────────────
  ///
  /// Loads the first page.
  Future<void> init() async {
    _currentPage = 1;
    await _load();
  }

  /// Clears all state back to its initial values, e.g. when the account changes.
  void reset() {
    _entries = [];
    _isLoading = false;
    _error = null;
    _moduleUnavailable = false;
    _hasFetched = false;
    _lastLoadedAt = null;
    _currentPage = 1;
    _totalCount = 0;
    _search = '';
    _dateFilter = TimesheetDateFilter.all;
    _groupBy = TimesheetGroupBy.none;
    notifyListeners();
  }

  /// Reloads from page 1 keeping the search and filters.
  ///
  /// Also re-checks which modules the server has installed.
  Future<void> refresh() async {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    _currentPage = 1;
    await _load();
  }

  /// Re-reads the current page in the background so entries added, edited or
  /// deleted on the Odoo side (web client, another device) show up without a
  /// pull-to-refresh or a cache clear.
  ///
  /// This provider lives for the whole session and the Timesheet tab sits in
  /// an IndexedStack, so its first load used to be the only one: nothing ever
  /// told it the server had moved on. Callers are "the user came back to this
  /// tab" and "the app returned to the foreground".
  ///
  /// Unlike [refresh] it keeps the list on screen (no shimmer), keeps the
  /// user's page / search / filter, and if the request fails it leaves what is
  /// showing alone. [maxAge] only debounces rapid tab switching.
  Future<void> refreshIfStale({
    Duration maxAge = const Duration(seconds: 10),
  }) async {
    if (_isLoading || _isRefreshingSilently) return;
    // The first load failed (at start-up before the session or company was
    // ready, a dropped request...): coming to the tab tries it again, with
    // the normal loading state. It used to wait for a load that had already
    // succeeded, so the screen stayed empty until pull-to-refresh or a
    // restart.
    if (!_hasFetched) {
      if (_error != null) await _load();
      return;
    }
    final last = _lastLoadedAt;
    if (last != null && DateTime.now().difference(last) < maxAge) return;
    _isRefreshingSilently = true;
    try {
      await _load(silent: true);
    } finally {
      _isRefreshingSilently = false;
    }
  }

  /// ── Search ─────────────────────────────────────────────────────────────────
  ///
  /// Sets the search text and reloads from page 1.
  Future<void> setSearch(String value) async {
    if (_search == value) return;
    _search = value;
    _currentPage = 1;
    await _load();
  }

  /// ── Date filter ────────────────────────────────────────────────────────────
  ///
  /// Sets the date filter and reloads from page 1.
  Future<void> setDateFilter(TimesheetDateFilter f) async {
    if (_dateFilter == f) return;
    _dateFilter = f;
    _currentPage = 1;
    await _load();
  }

  /// ── Group by ───────────────────────────────────────────────────────────────
  ///
  /// Sets the grouping and reloads from page 1.
  Future<void> setGroupBy(TimesheetGroupBy g) async {
    if (_groupBy == g) return;
    _groupBy = g;
    _currentPage = 1;
    notifyListeners();
    await _load();
  }

  /// ── Pagination ─────────────────────────────────────────────────────────────
  ///
  /// Loads the next page, if any.
  Future<void> nextPage() async {
    if (!canGoNext) return;
    _currentPage++;
    await _load();
  }

  /// Loads the previous page, if any.
  Future<void> prevPage() async {
    if (!canGoPrev) return;
    _currentPage--;
    await _load();
  }

  /// ── Clear ──────────────────────────────────────────────────────────────────
  ///
  /// Resets the date filter, search and grouping, then reloads from page 1.
  Future<void> clearFilters() async {
    _dateFilter = TimesheetDateFilter.all;
    _search = '';
    _groupBy = TimesheetGroupBy.none;
    _currentPage = 1;
    await _load();
  }

  /// Clears the search text and reloads from page 1, re-checking the server's
  /// installed modules first.
  Future<void> refreshAndClearSearch() async {
    OdooSessionManager.recheckServer();
    _search = '';
    _currentPage = 1;
    await _load();
  }

  /// ── Internal load ──────────────────────────────────────────────────────────
  ///
  /// [silent] is the background refresh used by [refreshIfStale]: it never
  /// shows the loading state or an error, so a failed attempt leaves the list
  /// exactly as it was.
  Future<void> _load({bool silent = false}) async {
    // Tag this call so a slower, older request (e.g. for a search term that
    // has since been cleared or changed) can tell it's been superseded and
    // discard its result instead of overwriting newer data once it lands.
    // A user action during a silent refresh bumps this too, which is what
    // discards the silent result.
    final myRequestId = ++_requestId;
    if (!silent) {
      _isLoading = true;
      _error = null;
      _moduleUnavailable = false;
      notifyListeners();
    }
    try {
      if (!await TimesheetAvailabilityService.isAvailable()) {
        if (myRequestId != _requestId) return;
        _moduleUnavailable = true;
        _entries = [];
        _totalCount = 0;
        _hasFetched = true;
        _lastLoadedAt = DateTime.now();
        return;
      }
      // Search/filter are snapshotted so a mid-flight change can't mix old
      // and new parameters between the two fetches below.
      // When group-by is active, fetch all records in one go so groups are
      // never split across pages.
      final search = _search;
      final dateFilter = _dateFilter;
      final isGrouped = _groupBy != TimesheetGroupBy.none;
      var page = _currentPage;
      var (count, entries) = await _service.fetchPaged(
        page: isGrouped ? 1 : page,
        search: search,
        dateFilter: dateFilter,
        limit: isGrouped ? 10000 : null,
      );
      if (myRequestId != _requestId) return;

      // Records were deleted elsewhere and the page the user is on no longer
      // exists: step back to the last real page instead of showing an empty
      // list that still claims there are `count` records. The page number is
      // only committed once this fetch succeeds, so a failure keeps the page
      // and entries on screen consistent.
      if (silent && entries.isEmpty && count > 0 && page > 1) {
        page = totalPagesFor(count);
        (count, entries) = await _service.fetchPaged(
          page: page,
          search: search,
          dateFilter: dateFilter,
        );
        if (myRequestId != _requestId) return;
      }

      _currentPage = page;
      _moduleUnavailable = false;
      _error = null;
      _totalCount = count;
      _entries = entries;
      _hasFetched = true;
      _lastLoadedAt = DateTime.now();
    } catch (e) {
      if (myRequestId != _requestId) return;
      // A background refresh that fails is not worth interrupting the user
      // for: what is on screen is still the last good data.
      // Readable, and naming a missing module / the company problem.
      if (!silent) _error = OdooErrorMapper.toUserMessage(e);
    } finally {
      if (myRequestId == _requestId) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Last page number for [count] records at the service's page size.
  ///
  /// Returns the number of pages needed for [count] records, never below 1.
  @visibleForTesting
  static int totalPagesFor(int count) =>
      (count / TimesheetListService.pageSize).ceil().clamp(1, 999999);
}
