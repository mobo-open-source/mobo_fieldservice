import 'package:flutter/material.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../model/task_stats_model.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../services/task_stats_service.dart';

/// Loads and holds the task counts for the dashboard statistics grid.
///
/// Supports an initial load with shimmer, a pull-to-refresh that keeps data on
/// screen, and a throttled background refresh for when the user returns to the tab.
class TaskStatsProvider extends ChangeNotifier {
  /// Service that queries Odoo for the counts.
  final TaskStatsService _service;

  TaskStatsProvider({TaskStatsService? service})
    : _service = service ?? TaskStatsService();

  /// Latest counts; zeroed until the first load completes.
  TaskStats _stats = const TaskStats.empty();
  /// Whether a first load has succeeded.
  bool _isInitialized = false;
  /// Whether the initial load is running (drives the shimmer).
  bool _isLoading = false;
  /// Whether a pull-to-refresh is running.
  bool _isRefreshing = false;
  /// User-facing message of the last failed load or refresh, or null.
  String? _error;

  /// Throttles and de-duplicates background refreshes.
  final SilentRefreshGate _gate = SilentRefreshGate();

  /// Bumped by [reset] (company / account switch) so a background refresh
  /// that was already in flight can tell its result belongs to the old one.
  int _epoch = 0;

  /// The latest task counts.
  TaskStats get stats => _stats;
  /// Whether a first load has succeeded.
  bool get isInitialized => _isInitialized;
  /// Whether the initial load is running.
  bool get isLoading => _isLoading;
  /// Whether a pull-to-refresh is running.
  bool get isRefreshing => _isRefreshing;
  /// Message of the last failure, or null.
  String? get error => _error;

  /// Resets state so the next fetch() triggers a fresh load with shimmer.
  void reset() {
    _epoch++;
    _gate.invalidate();
    _isInitialized = false;
    _isLoading = false;
    _isRefreshing = false;
    _stats = const TaskStats.empty();
    _error = null;
    notifyListeners();
  }

  /// Initial load — shows full shimmer skeleton. No-op if already loaded.
  Future<void> fetch() async {
    if (_isInitialized || _isLoading || _isRefreshing) return;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      _stats = await _service.fetchTaskStats();
      _isInitialized = true;
      _gate.markFresh();
    } catch (e) {
      _error = 'Failed to load task overview.';
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Pull-to-refresh — keeps existing data visible, no shimmer.
  Future<void> refresh() async {
    if (_isLoading || _isRefreshing) return;
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();

    _isRefreshing = true;
    _error = null;
    notifyListeners();

    try {
      _stats = await _service.fetchTaskStats();
      _isInitialized = true;
      _gate.markFresh();
    } catch (e) {
      _error = 'Failed to refresh task overview.';
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  /// Re-reads the counts in the background so tasks created, completed or
  /// reassigned in Odoo show up when the user comes back to the Dashboard.
  ///
  /// Unlike [refresh] it never shows the shimmer (that is what
  /// `isRefreshing` drives) and never sets [error]: if the request fails the
  /// counts already on screen stay. A no-op until the first load has
  /// finished -- that one belongs to the screen.
  Future<void> refreshIfStale({
    Duration maxAge = SilentRefreshGate.defaultMaxAge,
  }) async {
    if (_isLoading || _isRefreshing) return;
    // The first load failed (at start-up before the session or company was
    // ready, a dropped request...): coming to the tab tries it again, with
    // the normal loading state. It used to wait for a load that had already
    // succeeded, so the screen stayed empty until pull-to-refresh or a
    // restart.
    if (!_isInitialized) {
      if (_error != null) await fetch();
      return;
    }
    await _gate.run(() async {
      final epoch = _epoch;
      final fresh = await _service.fetchTaskStats();
      // Company/account switched while this was in flight: it is the old
      // one's numbers.
      if (epoch != _epoch) return false;
      if (fresh != _stats) {
        _stats = fresh;
        notifyListeners();
      }
      return true;
    }, maxAge: maxAge);
  }
}
