import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'odoo_session_manager.dart';

/// Centralized offline cache for all dropdown/picker data (projects, users,
/// tags, customers, employees, products, stages, worksheet templates).
///
/// Strategy:
///   1. In-memory map for fast repeated access within the same session.
///   2. SharedPreferences for cross-session persistence (offline resilience).
///   3. 12-hour TTL: stale data is refreshed on the next fetch when online.
///   4. On Odoo failure (offline / network error): serve stale cache silently.
///
/// Usage:
///   final cache = DropdownCacheService.instance;
///   final projects = await cache.getProjects();
///   cache.preloadAll(); // fire-and-forget on startup
class DropdownCacheService {
  DropdownCacheService._();
  static final DropdownCacheService instance = DropdownCacheService._();

  static const _ttl = Duration(hours: 12);
  static const _prefix = 'dd_';

  final Map<String, List<Map<String, dynamic>>> _mem = {};
  final Map<String, DateTime> _ts = {};

  // ── helpers ────────────────────────────────────────────────────────────────

  /// Namespace for every cache entry: server + database + user.
  ///
  /// Without this, entries lived under flat keys like `dd_projects`, so the
  /// projects/customers/employees/products cached while logged into one
  /// database were served to a *different* database — and the ids picked
  /// from those stale lists were then written back against the wrong
  /// database. Scoping the key makes that impossible by construction,
  /// rather than relying on every login/switch/logout path remembering to
  /// invalidate (several of them didn't).
  Future<String> _scope() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return 'anon';
      final host = Uri.tryParse(session.serverUrl)?.authority ??
          session.serverUrl;
      return '$host|${session.database}|${session.odooSession.userId}';
    } catch (_) {
      return 'anon';
    }
  }

  bool _isStale(String key) {
    final t = _ts[key];
    return t == null || DateTime.now().difference(t) > _ttl;
  }

  /// Persist to disk — runs fire-and-forget; never blocks callers.
  Future<void> _persist(String key, List<Map<String, dynamic>> data) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('$_prefix$key', jsonEncode(data));
      await p.setInt('$_prefix${key}_ts', DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Load from disk into memory (no-op if already loaded).
  Future<void> _loadFromDisk(String key) async {
    if (_mem.containsKey(key)) return;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('$_prefix$key');
      final tsMs = p.getInt('$_prefix${key}_ts');
      if (raw != null && raw.isNotEmpty) {
        _mem[key] = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
        if (tsMs != null) {
          _ts[key] = DateTime.fromMillisecondsSinceEpoch(tsMs);
        }
      }
    } catch (_) {}
  }

  /// Core get-or-fetch: loads disk → serves memory → refreshes from Odoo when stale.
  Future<List<Map<String, dynamic>>> _get(
    String rawKey,
    Future<List<Map<String, dynamic>>> Function() fetcher, {
    bool forceRefresh = false,
  }) async {
    // 0. Bind this entry to the logged-in account (see [_scope]).
    final key = '${await _scope()}:$rawKey';

    // 1. Load persisted data into memory if this is the first access this session.
    await _loadFromDisk(key);

    // 2. Return in-memory data if still fresh (and not forced).
    if (!forceRefresh && _mem.containsKey(key) && !_isStale(key)) {
      return _mem[key]!;
    }

    // 3. Try to refresh from Odoo.
    try {
      final fresh = await fetcher();
      if (fresh.isNotEmpty) {
        _mem[key] = fresh;
        _ts[key] = DateTime.now();
        _persist(key, fresh).ignore(); // fire-and-forget disk write
      }
    } catch (_) {
      // Odoo unreachable (offline) — silently serve stale cache below.
    }

    return _mem[key] ?? [];
  }

  // ── Public API ──────────────────────────────────────────────────────────────

  /// FSM projects visible to the selected company.
  Future<List<Map<String, dynamic>>> getProjects({bool forceRefresh = false}) =>
      _get('projects', _fetchProjects, forceRefresh: forceRefresh);

  /// Internal users (assignees).
  Future<List<Map<String, dynamic>>> getUsers({bool forceRefresh = false}) =>
      _get('users', _fetchUsers, forceRefresh: forceRefresh);

  /// Project tags.
  Future<List<Map<String, dynamic>>> getTags({bool forceRefresh = false}) =>
      _get('tags', _fetchTags, forceRefresh: forceRefresh);

  /// Customers / res.partner (top 500 alphabetically).
  Future<List<Map<String, dynamic>>> getCustomers({bool forceRefresh = false}) =>
      _get('customers', _fetchCustomers, forceRefresh: forceRefresh);

  /// Active HR employees.
  Future<List<Map<String, dynamic>>> getEmployees({bool forceRefresh = false}) =>
      _get('employees', _fetchEmployees, forceRefresh: forceRefresh);

  /// Storable products (top 500 alphabetically).
  Future<List<Map<String, dynamic>>> getProducts({bool forceRefresh = false}) =>
      _get('products', _fetchProducts, forceRefresh: forceRefresh);

  /// Stages for a specific project (cached per project-id).
  Future<List<Map<String, dynamic>>> getStagesForProject(
    int projectId, {
    bool forceRefresh = false,
  }) =>
      _get('stages_$projectId', () => _fetchStagesForProject(projectId),
          forceRefresh: forceRefresh);

  /// All task stages (used when no project is selected).
  Future<List<Map<String, dynamic>>> getAllStages({bool forceRefresh = false}) =>
      _get('stages_all', _fetchAllStages, forceRefresh: forceRefresh);

  /// Active worksheet templates.
  Future<List<Map<String, dynamic>>> getWorksheetTemplates({
    bool forceRefresh = false,
  }) =>
      _get('worksheet_templates', _fetchWorksheetTemplates,
          forceRefresh: forceRefresh);

  /// Preload all data concurrently in the background.
  /// Call once at startup (fire-and-forget) so forms load instantly.
  Future<void> preloadAll() async {
    await Future.wait(
      [
        getProjects(),
        getUsers(),
        getTags(),
        getCustomers(),
        getEmployees(),
        getProducts(),
        getAllStages(),
        getWorksheetTemplates(),
      ],
      eagerError: false,
    );
  }

  /// Clear all in-memory state (does NOT wipe disk — stale disk data is still
  /// usable offline). Call after logout so a different account starts clean.
  void invalidateMemory() {
    _mem.clear();
    _ts.clear();
  }

  /// Wipe both memory and persisted cache (call on logout / account switch).
  Future<void> invalidateAll() async {
    invalidateMemory();
    try {
      final p = await SharedPreferences.getInstance();
      final keys = p.getKeys().where((k) => k.startsWith(_prefix)).toList();
      for (final k in keys) {
        await p.remove(k);
      }
    } catch (_) {}
  }

  /// Invalidate a single entry (for the logged-in account) so the next
  /// request re-fetches it.
  Future<void> invalidate(String rawKey) async {
    final key = '${await _scope()}:$rawKey';
    _mem.remove(key);
    _ts.remove(key);
  }

  // ── Odoo fetchers ───────────────────────────────────────────────────────────

  Future<List<Map<String, dynamic>>> _fetchProjects() async {
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    if (companyId == null) return [];
    final r = await OdooSessionManager.callKwWithCompany(
      {
        'model': 'project.project',
        'method': 'search_read',
        'args': [
          [
            ['is_fsm', '=', true]
          ]
        ],
        'kwargs': {'fields': ['id', 'name'], 'order': 'name asc', 'limit': 500},
      },
      companyId: companyId,
      allowedCompanyIds: [companyId],
    );
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchUsers() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'search_read',
      'args': [
        [
          ['active', '=', true],
          ['share', '=', false]
        ]
      ],
      'kwargs': {'fields': ['id', 'name'], 'order': 'name asc', 'limit': 200},
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchTags() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'project.tags',
      'method': 'search_read',
      'args': [[]],
      'kwargs': {'fields': ['id', 'name'], 'order': 'name asc', 'limit': 200},
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchCustomers() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'res.partner',
      'method': 'search_read',
      'args': [[]],
      'kwargs': {
        'fields': ['id', 'name', 'phone'],
        'order': 'name asc',
        'limit': 500,
      },
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchEmployees() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'hr.employee',
      'method': 'search_read',
      'args': [
        [
          ['active', '=', true]
        ]
      ],
      'kwargs': {
        'fields': ['id', 'name', 'user_id'],
        'order': 'name asc',
        'limit': 200,
      },
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchProducts() async {
    final session = await OdooSessionManager.getCurrentSession();
    final isV17 = session?.version?.contains('17') == true;
    final List<dynamic> domain = isV17
        ? [
            ['type', 'in', const ['product']]
          ]
        : [
            ['is_storable', '=', true]
          ];
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'product.product',
      'method': 'search_read',
      'args': [domain],
      'kwargs': {
        'fields': [
          'id',
          'name',
          'display_name',
          'default_code',
          'uom_id',
          'list_price',
          'standard_price',
          'categ_id',
        ],
        'order': 'name asc',
        'limit': 500,
      },
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchStagesForProject(
      int projectId) async {
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    if (companyId == null) return [];
    final r = await OdooSessionManager.callKwWithCompany(
      {
        'model': 'project.task.type',
        'method': 'search_read',
        'args': [
          [
            ['project_ids', '=', projectId]
          ]
        ],
        'kwargs': {'fields': ['id', 'name'], 'order': 'sequence asc'},
      },
      companyId: companyId,
      allowedCompanyIds: [companyId],
    );
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchAllStages() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'project.task.type',
      'method': 'search_read',
      'args': [[]],
      'kwargs': {
        'fields': ['id', 'name'],
        'order': 'sequence asc',
        'limit': 300,
      },
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }

  Future<List<Map<String, dynamic>>> _fetchWorksheetTemplates() async {
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'worksheet.template',
      'method': 'search_read',
      'args': [
        [
          ['active', '=', true]
        ]
      ],
      'kwargs': {'fields': ['id', 'name'], 'order': 'name asc', 'limit': 100},
    });
    if (r is! List) return [];
    return r.whereType<Map<String, dynamic>>().toList();
  }
}
