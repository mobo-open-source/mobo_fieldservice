import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../model/shift_model.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../services/shift_service.dart';

/// "My Shifts" -- Odoo's own filter on the Planning lists.
enum ShiftFilter { mine }

/// How the shifts list is grouped; [label] is shown in the filter sheet and bar.
enum ShiftGroupBy {
  none('None'),
  day('Day'),
  status('Status'),
  project('Project');

  const ShiftGroupBy(this.label);
  /// Text shown to the user for this grouping.
  final String label;
}

/// State of the Odoo 20 Shifts list (the Task tab on Odoo 20).
class ShiftListProvider extends ChangeNotifier {
  /// Creates the provider; a [service] can be injected (for tests), otherwise a
  /// default [ShiftService] is used.
  ShiftListProvider({ShiftService? service})
    : _service = service ?? ShiftService();

  /// Backend access for loading shifts.
  final ShiftService _service;
  /// Number of shifts per page when the list is not grouped.
  static const int pageSize = 20;

  /// Shifts of the current page (or all matching shifts when grouped).
  List<ShiftModel> _shifts = [];
  /// Total number of shifts matching the current search and filters.
  int _total = 0;
  /// Current 1-based page number.
  int _page = 1;
  /// Applied search text.
  String _search = '';
  /// Selected status filters; empty means any status.
  Set<ShiftState> _states = {};
  /// Whether the list is limited to the user's own shifts ("My Shifts").
  bool _mine = true;
  /// Current grouping.
  ShiftGroupBy _groupBy = ShiftGroupBy.none;
  /// True while a non-silent fetch is running.
  bool _isLoading = false;
  /// True once a first fetch has finished (successfully or not).
  bool _hasFetched = false;
  /// Error of the last failed fetch, or null.
  Object? _error;
  /// Timer that delays search requests until typing pauses.
  Timer? _debounce;
  /// Set on dispose so late async results do not notify listeners.
  bool _disposed = false;

  /// Bumped by every fetch/reset: a reply that arrives after a newer request
  /// was made is dropped instead of overwriting the newer page.
  int _generation = 0;

  List<ShiftModel> get shifts => _shifts;
  int get total => _total;
  int get page => _page;
  String get search => _search;
  Set<ShiftState> get states => _states;
  bool get mine => _mine;
  ShiftGroupBy get groupBy => _groupBy;
  bool get isLoading => _isLoading;
  bool get hasFetched => _hasFetched;
  Object? get error => _error;

  /// Number of pages for [total] results, never less than 1.
  int get totalPages => _total == 0 ? 1 : ((_total - 1) ~/ pageSize) + 1;
  bool get canGoPrev => _page > 1;
  bool get canGoNext => _page < totalPages;
  /// Number of active filters: selected statuses plus "My Shifts" if on.
  int get filterCount => _states.length + (_mine ? 1 : 0);
  /// Whether any filter or grouping is applied.
  bool get hasActiveFilter =>
      filterCount > 0 || _groupBy != ShiftGroupBy.none;

  /// Same format as the task list: "1–20 / 394".
  /// When grouped, shows group range in the same format: "1–N / N".
  String get paginationText {
    if (_groupBy != ShiftGroupBy.none) {
      final n = grouped.length;
      return n == 0 ? '0 / 0' : '1–$n / $n';
    }
    if (_total == 0) return '0 / 0';
    final from = (_page - 1) * pageSize + 1;
    final to = _page * pageSize < _total ? _page * pageSize : _total;
    return '$from–$to / $_total';
  }

  /// The current page split into groups, in list order (map literals keep
  /// insertion order) -- except Status, whose groups come in the status
  /// order (Draft, Scheduled, In Progress, Completed), as Odoo orders the
  /// groups of a selection field.
  Map<String, List<ShiftModel>> get grouped {
    final map = <String, List<ShiftModel>>{};
    for (final s in _shifts) {
      map.putIfAbsent(groupKey(s, _groupBy), () => []).add(s);
    }
    if (_groupBy == ShiftGroupBy.status) {
      return {
        for (final state in ShiftState.values)
          if (map[state.label] != null) state.label: map[state.label]!,
      };
    }
    return map;
  }

  /// Returns the group heading of shift [s] for grouping [by]: its day, status
  /// label or project name, with placeholders for unscheduled or project-less
  /// shifts.
  static String groupKey(ShiftModel s, ShiftGroupBy by) => switch (by) {
    ShiftGroupBy.none => '',
    ShiftGroupBy.day =>
      s.start == null ? 'Not scheduled' : DateFormat('EEE, MMM d').format(s.start!),
    ShiftGroupBy.status => s.state.label,
    ShiftGroupBy.project => s.project?.name ?? 'No project',
  };

  /// Performs the first load, unless one has already happened or is running.
  Future<void> init() async {
    if (_hasFetched || _isLoading) return;
    await fetch();
  }

  /// [silent] keeps the current list on screen while reloading (and on a
  /// failure), instead of the loading/error states.
  Future<void> fetch({bool silent = false}) async {
    final gen = ++_generation;
    if (!silent) {
      _isLoading = true;
      _error = null;
      _notify();
    }
    try {
      // When group-by is active, fetch all records so each group contains
      // all its shifts — a 20-record page would split groups across pages.
      final fetchOffset = _groupBy != ShiftGroupBy.none ? 0 : (_page - 1) * pageSize;
      final fetchLimit  = _groupBy != ShiftGroupBy.none ? 10000 : pageSize;
      final result = await _service.fetchShifts(
        search: _search,
        states: _states,
        mine: _mine,
        offset: fetchOffset,
        limit: fetchLimit,
      );
      if (gen != _generation) return;
      // The page emptied under us (e.g. its last shift was deleted): go to
      // the new last page.
      if (result.shifts.isEmpty && result.total > 0 && _page > 1) {
        _page = ((result.total - 1) ~/ pageSize) + 1;
        _isLoading = false;
        await fetch(silent: silent);
        return;
      }
      _shifts = result.shifts;
      _total = result.total;
      _error = null;
      _hasFetched = true;
      _lastLoadedAt = DateTime.now();
    } catch (e) {
      if (gen != _generation) return;
      if (!silent || _shifts.isEmpty) _error = e;
      _hasFetched = true;
    } finally {
      if (gen == _generation) {
        _isLoading = false;
        _notify();
      }
    }
  }

  /// Reload after a change elsewhere (create, edit, publish, ...), a
  /// pull-to-refresh or Retry.
  Future<void> refresh() {
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();
    return fetch(silent: _shifts.isNotEmpty);
  }

  /// When the list last matched the server.
  DateTime? _lastLoadedAt;

  /// Re-reads the list quietly when the Shift tab is shown again or the app
  /// comes back, so shifts created, started or completed in Odoo (or on
  /// another device) appear without a restart -- the other tabs already did
  /// this, the Shift tab didn't. Debounced by [maxAge]; a list that failed
  /// to load is tried again with the normal loading state. Nothing to do
  /// before the screen's own first load.
  Future<void> refreshIfStale({
    Duration maxAge = const Duration(seconds: 10),
  }) async {
    if (!_hasFetched || _isLoading) return;
    if (_error != null && _shifts.isEmpty) {
      await fetch();
      return;
    }
    final last = _lastLoadedAt;
    if (last != null && DateTime.now().difference(last) < maxAge) return;
    await fetch(silent: true);
  }

  /// After a company switch: the other company's shifts, from page 1 (its
  /// page 3 may not exist), keeping the user's search and filters -- as
  /// mobo_CRM reloads its lists. Nothing to do before the list was first
  /// shown; it loads the new company then.
  Future<void> reloadForCompany() async {
    if (!_hasFetched) return;
    _page = 1;
    await fetch();
  }

  /// Applies [value] as the search text after a 400 ms pause in typing, resetting
  /// to page 1 and reloading. Unchanged text does nothing.
  void setSearch(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (value.trim() == _search) return;
      _search = value.trim();
      _page = 1;
      fetch();
    });
  }

  /// Replaces the "My Shifts", status and grouping filters, returns to page 1 and
  /// reloads.
  Future<void> applyFilters({
    required bool mine,
    required Set<ShiftState> states,
    required ShiftGroupBy groupBy,
  }) async {
    _mine = mine;
    _states = {...states};
    _groupBy = groupBy;
    _page = 1;
    await fetch();
  }

  /// Removes every filter (including "My Shifts") and the grouping, returns to
  /// page 1 and reloads. The search text is kept.
  Future<void> clearFilters() async {
    _mine = false;
    _states = {};
    _groupBy = ShiftGroupBy.none;
    _page = 1;
    await fetch();
  }

  /// Moves to the next page and reloads; does nothing on the last page.
  void nextPage() {
    if (!canGoNext) return;
    _page++;
    fetch();
  }

  /// Moves to the previous page and reloads; does nothing on the first page.
  void prevPage() {
    if (!canGoPrev) return;
    _page--;
    fetch();
  }

  /// Logout / account switch: forget everything from the old account.
  void reset() {
    _debounce?.cancel();
    _generation++;
    _shifts = [];
    _total = 0;
    _page = 1;
    _search = '';
    _states = {};
    _mine = true;
    _groupBy = ShiftGroupBy.none;
    _isLoading = false;
    _hasFetched = false;
    _lastLoadedAt = null;
    _error = null;
    _notify();
  }

  /// Notifies listeners unless the provider has been disposed.
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Marks the provider disposed and cancels any pending search debounce.
  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    super.dispose();
  }
}
