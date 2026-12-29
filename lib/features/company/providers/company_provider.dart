

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/appsession.dart';
import '../../../core/services/odoo_session_manager.dart';

// Using raw maps for companies to avoid model dependency and ensure UI compatibility

/// Owns the list of companies the signed-in user can access and which one is active.
///
/// The active company (`res.users.company_id`) and the multi-company selection
/// sent as `allowed_company_ids` are persisted in shared preferences and pushed
/// into the Odoo session. The company list is cached per account so the selector
/// still works offline, and a switch made offline is queued and applied later.
class CompanyProvider extends ChangeNotifier {
  /// Companies the user may access, as `{id, name}` maps.
  List<Map<String, dynamic>> _companies = [];
  /// Id of the active company, or null when unknown.
  int? _selectedCompanyId;
  /// Multi-company selection for request context (allowed_company_ids)
  List<int> _selectedAllowedCompanyIds = [];
  /// Whether the company list is being loaded.
  bool _loading = false;
  /// Whether a company switch is in progress.
  bool _switching = false;
  /// Message of the last load or switch failure, if any.
  String? _error;

  /// initialize() requested while one is in flight: run it again afterwards
  /// instead of dropping it.
  bool _rerunQueued = false;

  /// Bumped whenever the user changes the selection (switch, ticks). A
  /// reload that started before -- opening the switcher starts one -- then
  /// leaves the new choice alone instead of putting back (and even writing
  /// to the server) the company it read before the switch.
  int _selectionEpoch = 0;
  /// Backoff retries after a failed load (a cold start often happens before the
  /// network / server is usable).
  Timer? _retryTimer;
  /// Number of automatic retries already attempted; indexes [_retryDelays].
  int _retryAttempt = 0;
  /// Delays between automatic retries after a failed load.
  static const _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
  ];

  /// The companies the user may access, as `{id, name}` maps.
  List<Map<String, dynamic>> get companies => _companies;
  /// Id of the active company, or null when unknown.
  int? get selectedCompanyId => _selectedCompanyId;
  /// Companies sent as `allowed_company_ids` with every request; always includes the active one.
  List<int> get selectedAllowedCompanyIds => _selectedAllowedCompanyIds;
  /// Whether the company list is being loaded.
  bool get isLoading => _loading;
  /// Whether a company switch is in progress.
  bool get isSwitching => _switching;
  /// Message of the last failure, or null.
  String? get error => _error;

  /// The map of the active company from [companies], or null when there is none.
  Map<String, dynamic>? get selectedCompany {
    if (_selectedCompanyId == null) return null;
    try {
      return _companies.firstWhere((c) => c['id'] == _selectedCompanyId);
    } catch (e) {
      return null;
    }
  }

  /// Update the selected allowed companies for RPC context injection.
  /// This does not change the active company; it controls allowed_company_ids.
  /// Update the selected allowed companies for RPC context injection.
  /// This does not change the active company; it controls allowed_company_ids.
  Future<void> setAllowedCompanies(List<int> allowedIds) async {
    _selectionEpoch++;
    // Filter to companies available to the user
    final availableIds = _companies.map((c) => c['id'] as int).toSet();
    final filtered = allowedIds
        .where((id) => availableIds.contains(id))
        .toList();
    // Ensure active company is present
    if (_selectedCompanyId != null && !filtered.contains(_selectedCompanyId)) {
      filtered.add(_selectedCompanyId!);
    }
    _selectedAllowedCompanyIds = filtered;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'selected_allowed_company_ids',
      _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
    );
    // Several companies chosen on purpose = a custom selection; only the
    // active company = back to the default.
    await OdooSessionManager.saveCustomAllowedCompanyIds(
      filtered,
      active: _selectedCompanyId,
    );

    // Update session context
    if (_selectedCompanyId != null) {
      await OdooSessionManager.updateCompanySelection(
        companyId: _selectedCompanyId!,
        allowedCompanyIds: _selectedAllowedCompanyIds,
      );
    }
    notifyListeners();
  }

  // ── Offline cache of the company list ───────────────────────────────────
  //
  // The list is read from the server, so with no connection (or an
  // unreachable server) the pill used to show "No companies" even though the
  // user belongs to some. The last successful list is kept on the device,
  // per account, and shown instead.

  /// Shared-preferences key under which the company list of session [s] is cached.
  String _cacheKey(AppSessionData s) =>
      'company_list_cache_${s.userId}_${s.database}_${s.serverUrl}';

  /// Stores the current company ids and names in the offline cache for session [s]. Failures are ignored.
  Future<void> _saveCompaniesCache(AppSessionData s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final slim = [
        for (final c in _companies)
          {'id': c['id'], 'name': c['name']?.toString() ?? ''},
      ];
      await prefs.setString(_cacheKey(s), jsonEncode(slim));
    } catch (_) {}
  }

  /// Fills the list (and a valid selection) from the cache. Returns false if
  /// there is nothing cached for this account.
  Future<bool> _restoreCompaniesFromCache(AppSessionData s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey(s));
      if (raw == null) return false;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return false;
      final list = <Map<String, dynamic>>[
        for (final e in decoded)
          if (e is Map && e['id'] is int)
            {'id': e['id'], 'name': e['name']?.toString() ?? ''},
      ];
      if (list.isEmpty) return false;
      _applyOfflineCompanies(s, list, prefs);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Last resort when nothing is cached: at least show the company the
  /// session is already working in, instead of "No companies".
  bool _useSessionCompany(AppSessionData s) {
    final id = s.companyId;
    if (id <= 0) return false;
    _applyOfflineCompanies(s, [
      {'id': id, 'name': 'Current company'},
    ], null);
    return true;
  }

  /// Applies an offline company list [list] for session [s] without contacting the server.
  ///
  /// Selects the pending, saved or session company when it is in the list (else the
  /// first one) and restores a custom multi-company selection from [prefs] when
  /// present; otherwise only the active company is allowed. Clears [_error].
  void _applyOfflineCompanies(
    AppSessionData s,
    List<Map<String, dynamic>> list,
    SharedPreferences? prefs,
  ) {
    final ids = list.map((c) => c['id'] as int).toList();
    _companies = list;
    final wanted =
        prefs?.getInt('pending_company_id') ??
        prefs?.getInt('selected_company_id') ??
        s.companyId;
    _selectedCompanyId = ids.contains(wanted) ? wanted : ids.first;
    final custom =
        (prefs?.getStringList(OdooSessionManager.customCompanySelectionKey) ??
                const <String>[])
            .map((e) => int.tryParse(e) ?? -1)
            .where((e) => ids.contains(e))
            .toList();
    _selectedAllowedCompanyIds = custom.isNotEmpty
        ? custom
        : [_selectedCompanyId!];
    if (!_selectedAllowedCompanyIds.contains(_selectedCompanyId)) {
      _selectedAllowedCompanyIds = [
        ..._selectedAllowedCompanyIds,
        _selectedCompanyId!,
      ];
    }
    _error = null;
  }

  /// Manual retry (tapping the "No companies" pill).
  Future<void> retry() {
    _retryAttempt = 0;
    return initialize();
  }

  /// Schedules the next automatic reload of the company list using [_retryDelays]; stops after the last delay.
  void _scheduleRetry() {
    _retryTimer?.cancel();
    if (_retryAttempt >= _retryDelays.length) return;
    final delay = _retryDelays[_retryAttempt++];
    _retryTimer = Timer(delay, () {
      if (!_loading) initialize();
    });
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  /// Loads the company list and restores the saved selection.
  ///
  /// Shows the cached list first, then reads the user's companies from Odoo. The
  /// active company is chosen as pending switch, saved choice, server company, then
  /// first available. Unless the user chose several companies, only the active one is
  /// allowed. The result is persisted, pushed into the session, and a pending or
  /// differing company is written to the server on a best-effort basis. If the load
  /// fails it falls back to the cached list (or the session's own company) and
  /// schedules a retry. A call made while a load is running is queued and re-run
  /// afterwards, and a load is abandoned quietly if the user changed the selection
  /// meanwhile.
  Future<void> initialize() async {
    if (_loading) {
      _rerunQueued = true;
      return;
    }
    _retryTimer?.cancel();
    _loading = true;
    _error = null;
    notifyListeners();
    final epoch = _selectionEpoch;
    AppSessionData? knownSession;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      knownSession = session;
      if (session == null || session.userId == null) {
        // No session -> show local cache if available
        _companies = [];
        _selectedCompanyId = null;
        _loading = false;
        notifyListeners();
        return;
      }

      // Show the last known list straight away; the server call below
      // refreshes it (and replaces it) when it succeeds.
      if (_companies.isEmpty && await _restoreCompaniesFromCache(session)) {
        notifyListeners();
      }

      // 1) Load companies from backend (network-first)
      final userRes = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [session.userId],
          ['company_id', 'company_ids'],
        ],
        'kwargs': {},
      });

      // An empty / failed reply is not "the user has no companies": treat it
      // as a failed load so the cached list is kept.
      if (userRes is! List || userRes.isEmpty) {
        throw Exception('Could not load the company list.');
      }

      List<int> companyIds = [];
      int? currentCompanyId;
      if (userRes is List && userRes.isNotEmpty) {
        final row = userRes.first as Map<String, dynamic>;
        if (row['company_ids'] is List) {
          final raw = row['company_ids'] as List;
          companyIds = raw.whereType<int>().toList();
        }
        if (row['company_id'] is List && (row['company_id'] as List).isNotEmpty) {
          currentCompanyId = (row['company_id'] as List).first as int?;
        }
      }

      if (companyIds.isEmpty) {
        _companies = [];
        _selectedCompanyId = currentCompanyId;
        // Clear local cache because server says none
        _loading = false;
        notifyListeners();
        return;
      }

      final companiesRes = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'res.company',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', companyIds],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'order': 'name asc',
        },
      });

      final serverCompanies = (companiesRes is List)
          ? companiesRes.cast<Map<String, dynamic>>()
          : <Map<String, dynamic>>[];

      if (serverCompanies.isNotEmpty) {
        _companies = serverCompanies;
        _error = null;
        // Keep a copy so the pill still works offline
        await _saveCompaniesCache(session);
        _retryAttempt = 0;
      } else if (_companies.isEmpty) {
        // Server returned nothing (unexpected) and there's no cached list.
        throw Exception('Could not load the company list.');
      }

      // The user switched (or ticked companies) while this was loading:
      // keep their choice -- the list above is all this reload adds.
      if (epoch != _selectionEpoch) return;

      // Restore selection from SharedPreferences and ensure invariants
      final prefs = await SharedPreferences.getInstance();
      final restoredId = prefs.getInt('selected_company_id');
      final pendingId = prefs.getInt('pending_company_id');

      // Selected company precedence: pending -> restored -> server current -> first
      int? desiredId =
          pendingId ?? restoredId ?? currentCompanyId ?? (companyIds.isNotEmpty ? companyIds.first : null);
      _selectedCompanyId = desiredId;

      // Allowed companies: restored subset or all
      List<int> defaultAllowed = companyIds;
      // Only the active company, like Odoo's web client, unless the user
      // deliberately picked several (see OdooSessionManager).
      final custom = (await OdooSessionManager.getCustomAllowedCompanyIds())
          .where(companyIds.contains)
          .toList();
      _selectedAllowedCompanyIds = custom.isNotEmpty
          ? custom
          : (desiredId != null && companyIds.contains(desiredId)
              ? [desiredId]
              : defaultAllowed);
      if (_selectedCompanyId != null && !_selectedAllowedCompanyIds.contains(_selectedCompanyId)) {
        _selectedAllowedCompanyIds = [..._selectedAllowedCompanyIds, _selectedCompanyId!];
      }

      // Enforce invariants: ensure we always have a valid selected company.
      if (_selectedCompanyId == null || !companyIds.contains(_selectedCompanyId)) {
        if (companyIds.isNotEmpty) {
          _selectedCompanyId = companyIds.first;
        }
      }

      // Ensure allowed list includes the active company and persist immediately
      if (_selectedCompanyId != null && !_selectedAllowedCompanyIds.contains(_selectedCompanyId)) {
        _selectedAllowedCompanyIds = [..._selectedAllowedCompanyIds, _selectedCompanyId!];
      }

      // Persist selection and allowed ids for stability across app launches
      final prefs2 = await SharedPreferences.getInstance();
      if (_selectedCompanyId != null) {
        await prefs2.setInt('selected_company_id', _selectedCompanyId!);
      }
      await prefs2.setStringList(
        'selected_allowed_company_ids',
        _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
      );

      // Update session company context immediately (best-effort)
      if (_selectedCompanyId != null) {
        await OdooSessionManager.updateCompanySelection(
          companyId: _selectedCompanyId!,
          allowedCompanyIds: _selectedAllowedCompanyIds,
        );
      }

      // Try to apply pending switch online (best effort) -- unless the user
      // switched meanwhile.
      if (epoch != _selectionEpoch) return;
      if (pendingId != null && companyIds.contains(pendingId)) {
        try {
          await _applyCompanyOnServer(session.userId!, pendingId);
          await OdooSessionManager.reauthenticateForCompanyChange();
          await OdooSessionManager.restoreSession(companyId: pendingId);
          await prefs.remove('pending_company_id');
        } catch (_) {}
      } else if (desiredId != null && currentCompanyId != desiredId && companyIds.contains(desiredId)) {
        try {
          await _applyCompanyOnServer(session.userId!, desiredId);
          await OdooSessionManager.reauthenticateForCompanyChange();
          await OdooSessionManager.restoreSession(companyId: desiredId);
        } catch (_) {}
      }
    } catch (e) {
      // Network/API failed -> fall back to the cached list (or, failing
      // that, the company the session is already using).
      if (_companies.isEmpty && knownSession != null) {
        final fromCache = await _restoreCompaniesFromCache(knownSession);
        if (!fromCache) _useSessionCompany(knownSession);
      }
      if (_companies.isEmpty) _error = e.toString();
      _scheduleRetry();
    } finally {
      _loading = false;
      notifyListeners();
      if (_rerunQueued) {
        _rerunQueued = false;
        unawaited(initialize());
      }
    }
  }

  /// Refresh only the companies list from the server/cache without altering
  /// current selection or allowed companies. Use after switching company to
  /// avoid race conditions that reset selection.
  Future<void> refreshCompaniesList() async {
    _loading = true;
    notifyListeners();

    try {
      // Try server first
      final list = await OdooSessionManager.getAllowedCompaniesList();
      if (list.isNotEmpty) {
        _companies = list;

      } else {
        // Fallback to local cache

      }
    } catch (_) {
      // Fallback to local cache on any error
      try {
      } catch (_) {}
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Makes [companyId] the active company.
  ///
  /// Writes it to the user on the server and rebinds the session. If that fails
  /// (typically offline) it is stored as a pending switch and applied locally for now.
  /// The selection and allowed companies are saved either way. Returns true only when
  /// the switch was applied on the server immediately.
  Future<bool> switchCompany(int companyId) async {

    if (_selectedCompanyId == companyId) return true;
    _selectionEpoch++;
    bool appliedImmediately = false;
    try {
      _switching = true;
      _error = null;
      notifyListeners();
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null || session.userId == null) {
        // Persist as pending and as selected for local context injection
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('selected_company_id', companyId);
        await prefs.setInt('pending_company_id', companyId);
        _selectedCompanyId = companyId;
        // Ensure active company is part of allowed selection
        if (!await OdooSessionManager.hasCustomCompanySelection()) {
          _selectedAllowedCompanyIds = [companyId];
          await prefs.setStringList(
            'selected_allowed_company_ids',
            [companyId.toString()],
          );
        } else if (!_selectedAllowedCompanyIds.contains(companyId)) {
          _selectedAllowedCompanyIds = [
            ..._selectedAllowedCompanyIds,
            companyId,
          ];
          await prefs.setStringList(
            'selected_allowed_company_ids',
            _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
          );
        }
        notifyListeners();
        return false;
      }

      try {
        await _applyCompanyOnServer(session.userId!, companyId);
        // After server write, refresh and restore the session to bind company context
        await OdooSessionManager.reauthenticateForCompanyChange();
        await OdooSessionManager.restoreSession(companyId: companyId);
        appliedImmediately = true;
        // Clear any previous pending
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('pending_company_id');
      } catch (_) {
        // Queue as pending if failed (likely offline)
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('pending_company_id', companyId);
        appliedImmediately = false;
        // Update local session selection for offline context injection
        // Ensure active company is part of allowed selection
        List<int> allowed =
            await OdooSessionManager.hasCustomCompanySelection()
            ? _selectedAllowedCompanyIds
            : [companyId];
        if (!allowed.contains(companyId)) {
          allowed = [...allowed, companyId];
        }
        await OdooSessionManager.updateCompanySelection(
          companyId: companyId,
          allowedCompanyIds: allowed,
        );
      }

      // Persist selection for context injection regardless of server status
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('selected_company_id', companyId);
      // Ensure active company is included in allowed selection
      // Like Odoo's switcher: moving to another company works in just that
      // company, unless several were picked on purpose.
      if (!await OdooSessionManager.hasCustomCompanySelection()) {
        _selectedAllowedCompanyIds = [companyId];
      } else if (!_selectedAllowedCompanyIds.contains(companyId)) {
        _selectedAllowedCompanyIds = [..._selectedAllowedCompanyIds, companyId];
      }
      await prefs.setStringList(
        'selected_allowed_company_ids',
        _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
      );

      // Update local selection and notify
      _selectedCompanyId = companyId;
      notifyListeners();

      // Refresh companies list without touching current selection
      await refreshCompaniesList();
      return appliedImmediately;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    } finally {
      _switching = false;
      notifyListeners();
    }
  }

  /// Writes [companyId] as the default company of user [userId] on the server.
  Future<void> _applyCompanyOnServer(int userId, int companyId) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'write',
      'args': [
        [userId],
        {'company_id': companyId},
      ],
      'kwargs': {},
    });
  }

  /// Toggle a company in the allowed companies list
  /// The active company cannot be removed from allowed companies
  Future<void> toggleAllowedCompany(int companyId) async {
    _selectionEpoch++;
    if (_selectedAllowedCompanyIds.contains(companyId)) {
      // Cannot remove active company from allowed companies
      if (companyId == _selectedCompanyId) {
        return;
      }
      _selectedAllowedCompanyIds = _selectedAllowedCompanyIds
          .where((id) => id != companyId)
          .toList();
    } else {
      _selectedAllowedCompanyIds = [..._selectedAllowedCompanyIds, companyId];
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'selected_allowed_company_ids',
      _selectedAllowedCompanyIds.map((e) => e.toString()).toList(),
    );
    await OdooSessionManager.saveCustomAllowedCompanyIds(
      _selectedAllowedCompanyIds,
      active: _selectedCompanyId,
    );
    // Update session context
    if (_selectedCompanyId != null) {
      await OdooSessionManager.updateCompanySelection(
        companyId: _selectedCompanyId!,
        allowedCompanyIds: _selectedAllowedCompanyIds,
      );
    }
    notifyListeners();
  }

  /// Select all available companies as allowed companies
  Future<void> selectAllCompanies() async {
    final allIds = _companies.map((c) => c['id'] as int).toList();
    await setAllowedCompanies(allIds);
  }

  /// Deselect all companies except the active company
  Future<void> deselectAllCompanies() async {
    if (_selectedCompanyId != null) {
      await setAllowedCompanies([_selectedCompanyId!]);
    }
  }

  /// Check if a company is in the allowed companies list
  bool isCompanyAllowed(int companyId) {
    return _selectedAllowedCompanyIds.contains(companyId);
  }
}
