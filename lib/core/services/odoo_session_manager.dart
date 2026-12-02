import 'package:mobo_feild_service/core/utils/odoo_binary_normalizer.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'fsm_gateway.dart';
import 'module_probe.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import '../exceptions/non_json_response_exception.dart';
import '../models/appsession.dart';
import '../utils/server_url_utils.dart';
import 'secure_storage_service.dart';
import 'connectivity_service.dart';
import 'odoo_metadata_service.dart';
import 'database_expiry_service.dart';
import 'timesheet_availability_service.dart';
import 'planning_fsm_service.dart';
import 'company_country_service.dart';

/// Outcome of [OdooSessionManager.loginAndSaveSession].
///
/// `success` means a session was saved; `twoFactorEnabled` means the password was accepted but a
/// second factor is still required; `failed` covers bad credentials and other failures; and
/// `databaseExpired` means Odoo rejected the login because the database has expired.
enum LoginStatus { success, twoFactorEnabled, failed, databaseExpired }

/// Thrown by [OdooSessionManager._authenticateDetectingMfa] when the server
/// accepted the password but requires a second factor before the session
/// finalizes. This is Odoo's own, version-stable signal (see
/// `web/controllers/session.py::authenticate` — a 2FA-pending login
/// deliberately returns `{'uid': None}` as a *successful* JSON-RPC result,
/// not an error), so callers should check for this type directly instead of
/// pattern-matching the TypeError string that `OdooSession.fromSessionInfo`
/// happens to throw when handed that payload.
class MfaRequiredException implements Exception {
  @override
  String toString() => 'Two-factor authentication is required.';
}

/// Central manager of the Odoo session and of every RPC made to the server.
///
/// Owns the cached [OdooClient] and [AppSessionData]; handles login (including two-factor
/// detection), session restore and refresh with retries, company selection and context
/// injection, access checks, and the server-capability caches that must be reset whenever the
/// account or database changes. All members are static.
class OdooSessionManager {
  /// Session state
  static OdooClient? _client;
  /// In-memory copy of the active session, loaded from preferences on first use.
  static AppSessionData? _cachedSession;
  /// True while [refreshSession] runs, so concurrent callers do not re-authenticate twice.
  static bool _isRefreshing = false;
  /// When [_client] was last authenticated; decides whether it can be reused.
  static DateTime? _lastAuthTime;

  /// Cached per-session: does this server's `project.task` model have a
  /// given field at all? Generic counterpart to [hasTaskTemplateAncestorField]
  /// / [hasFsmDoneField] for the growing list of fields that only exist on
  /// some Odoo versions (`has_project_template`, the `_secondary` report
  /// flags, ...) -- requesting a field the server doesn't have fails the
  /// ENTIRE search_read/search_count with "Invalid field", not just that
  /// one value, so every one of these needs the same guard those two get.
  static final Map<String, bool> _projectTaskFieldExists = {};

  /// Whether this server's `project.task` model has [fieldName]. See
  /// [_projectTaskFieldExists].
  ///
  /// When it can't be told right now (no connection, session not ready) the
  /// answer is `false` -- or, with [strict], an error. Counts and lists use
  /// [strict]: their domain depends on the answer, and guessing "no" made
  /// the Dashboard count by the stage (Completed 0) while the list it opens,
  /// loaded a moment later, filtered by the state (3 done tasks). The load
  /// fails and is retried instead.
  static Future<bool> hasProjectTaskField(
    String fieldName, {
    bool strict = false,
  }) async {
    if (_projectTaskFieldExists.containsKey(fieldName)) {
      return _projectTaskFieldExists[fieldName]!;
    }
    try {
      // `fields_get` on the model itself, which every user may call. It used
      // to be a search on `ir.model.fields`, which Odoo lets only Access
      // Rights administrators read: for everyone else the refusal was cached
      // as "no such field" -- completed tasks were then counted by stage
      // instead of by state, and template tasks were counted too.
      final exists = await ModuleProbe.hasField('project.task', fieldName);
      _projectTaskFieldExists[fieldName] = exists;
      return exists;
    } catch (_) {
      // Can't tell right now (no connection, ...): asked again next time.
      if (strict) rethrow;
      return false;
    }
  }

  /// Odoo's own "closed" test on a task, as its web client's Open Tasks /
  /// Closed Tasks filters apply it: the task's STATE, never its stage column
  /// (a task sitting in a "Done" stage whose state is still open counts as
  /// open there). Odoo 18/19 have the stored `is_closed` flag for it; Odoo 17
  /// has no such field and filters on the state values directly; Odoo 16 has
  /// no task state at all (callers keep their stage-based fallback).
  static const List<String> openTaskStates = [
    '01_in_progress',
    '02_changes_requested',
    '03_approved',
    '04_waiting_normal',
  ];

  /// Whether this server can answer open/closed from the task state. Call it
  /// (it fills the field cache) before using [taskClosedLeaf].
  ///
  /// Strict (see [hasProjectTaskField]): it decides what Active and
  /// Completed mean, so it is never guessed.
  static Future<bool> hasStateBasedClosing() async =>
      await hasProjectTaskField('is_closed', strict: true) ||
      await hasProjectTaskField('state', strict: true);

  /// The ONE definition of an open ([closed] false) / closed task, as
  /// domain leaves. The Dashboard's Active / Completed tiles, the task list's
  /// Open / Closed filters those tiles open, and anything else that must agree
  /// with them, all take it from here -- so a tile can't count differently
  /// from the list it opens.
  ///
  /// * Odoo 17-19: the task's state (`is_closed`, Done or Cancelled), as
  ///   Odoo's own Open Tasks / Closed Tasks filters -- the ones the Field
  ///   Service app uses too; it defines no "done" filter of its own. Not
  ///   `fsm_done`: Odoo only sets it from Field Service's "Mark as done"
  ///   button and never recomputes it from the state (`_compute_fsm_done`
  ///   has no dependencies), so a task set to Done with the state button
  ///   stays `fsm_done = False`. Counting by it showed Completed 0 while the
  ///   list showed the 3 tasks Odoo calls Done.
  /// * Odoo 20: the shift's state (`fsm_done` is translated to
  ///   `state = 4_completed` by FsmGateway).
  /// * Odoo 16, which has no task state: the Done stage.
  ///
  /// Throws when it can't be told right now (see [hasStateBasedClosing]).
  static Future<List<dynamic>> taskClosedDomain({required bool closed}) async {
    if (await FsmGateway.isPlanning()) {
      return [
        ['fsm_done', '=', closed],
      ];
    }
    if (await hasStateBasedClosing()) return [taskClosedLeaf(closed)];
    const doneStage = [
      '|',
      ['stage_id.fold', '=', true],
      ['stage_id.name', 'ilike', 'done'],
    ];
    return closed ? [...doneStage] : ['!', ...doneStage];
  }

  /// Domain leaf for "closed" ([closed] true) / "open" (false) tasks.
  static List<dynamic> taskClosedLeaf(bool closed) {
    if (_projectTaskFieldExists['is_closed'] == true) {
      return ['is_closed', '=', closed];
    }
    return [
      'state',
      'in',
      closed ? const ['1_done', '1_canceled'] : openTaskStates,
    ];
  }

  /// Retry configuration
  static const int _maxRetries = 3;
  /// Base back-off delay between retries, multiplied by the attempt number.
  static const Duration _baseDelay = Duration(milliseconds: 500);
  /// How long an authenticated [_client] is reused before a new one is built.
  static const Duration _sessionCacheValidDuration = Duration(minutes: 5);

  /// Callbacks for session events
  static Function(AppSessionData)? _onSessionUpdated;
  /// Called when the session is cleared on logout.
  static Function()? _onSessionCleared;

  /// Set callbacks for session lifecycle events
  static void setSessionCallbacks({
    Function(AppSessionData)? onSessionUpdated,
    Function()? onSessionCleared,
  }) {
    _onSessionUpdated = onSessionUpdated;
    _onSessionCleared = onSessionCleared;
  }

  /// Check if an error is retryable
  static bool _isRetryableError(Object e) {
    if (e is SocketException) return true;
    if (e is TimeoutException) return true;
    if (e is http.ClientException) return true;

    final errorStr = e.toString().toLowerCase();
    return errorStr.contains('connection reset') ||
        errorStr.contains('timed out') ||
        errorStr.contains('connection refused');
  }

  /// Restore a previously saved session and force a company context
  static Future<bool> restoreSession({required int companyId}) async {
    if (companyId <= 0) return false;

    final saved = await getCurrentSession();
    if (saved == null) return false;

    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(saved.serverUrl);

      // Create client using stored session ID (no invalid casts)
      final OdooClient client = OdooClient(
        saved.serverUrl,
        sessionId: saved.odooSession,
      );

      // Ensure allowed companies include the requested one
      List<int> allowed = [...saved.allowedCompanyIds];

      // If the allowed list is empty, we might need to fetch defaults.
      // But if it's populated, we trust the user's selection and just ensure the active company is added.
      if (allowed.isEmpty && saved.userId != 0) {
        try {
          final userCompanies = await _fetchUserCompanies(client, saved.userId);
          final loadedAllowed =
              (userCompanies['company_ids'] as List<int>? ?? []);
          if (loadedAllowed.isNotEmpty) allowed = loadedAllowed;
        } catch (_) {}
      }

      // Ensure the target company is in the allowed list
      if (!allowed.contains(companyId)) {
        allowed.add(companyId);
      }

      final refreshed = saved.copyWith(
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
        selectedCompanyId: companyId,
        allowedCompanyIds: <int>{...allowed}.toList(),
        isStockUser: saved.isStockUser,
      );

      _client = client;
      _cachedSession = refreshed;
      _lastAuthTime = DateTime.now();
      await refreshed.saveToPrefs();
      ConnectivityService.instance.setCurrentServerUrl(refreshed.serverUrl);
      _onSessionUpdated?.call(refreshed);
      return true;
    } on NoInternetException catch (_) {
      return false;
    } on ServerUnreachableException catch (_) {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Check if an error is authentication-related — public so callers outside
  /// this file (e.g. AppEntry's startup sanity check) can tell a genuine
  /// expired/invalid session apart from a transient network error, instead
  /// of treating every exception as "log the user out".
  static bool isAuthError(Object e) {
    final errorStr = e.toString().toLowerCase();
    return errorStr.contains('401') ||
        errorStr.contains('unauthorized') ||
        errorStr.contains('access denied') ||
        errorStr.contains('invalid session') ||
        errorStr.contains('session expired') ||
        errorStr.contains('authentication') ||
        errorStr.contains('forbidden') ||
        errorStr.contains('403');
  }

  /// Get current session from cache or storage
  static Future<AppSessionData?> getCurrentSession() async {
    if (_cachedSession != null) return _cachedSession;

    // Try to restore from preferences
    try {
      final saved = await AppSessionData.fromPrefs();
      if (saved == null) return null;

      if (saved.odooSession.id.isNotEmpty) {
        final session = AppSessionData(
          odooSession: saved.odooSession,
          password: saved.password,
          serverUrl: saved.serverUrl,
          database: saved.database,
          version: saved.version,
        );
        return session;
      }

      // Re-authenticate to get fresh session
      final client = OdooClient(saved.serverUrl);
      final odooSession = await client.authenticate(
        saved.database,
        saved.userLogin,
        saved.password,
      );
      final sessionData = AppSessionData(
        odooSession: odooSession,
        password: saved.password,
        serverUrl: saved.serverUrl,
        database: saved.database,
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
        selectedCompanyId: saved.selectedCompanyId,
        allowedCompanyIds: saved.allowedCompanyIds,
        isStockUser: saved.isStockUser,
      );

      _client = client;
      _cachedSession = sessionData;
      _lastAuthTime = DateTime.now();
      ConnectivityService.instance.setCurrentServerUrl(saved.serverUrl);

      return sessionData;
    } catch (_) {
      return null;
    }
  }

  /// Check if current session is valid (not expired)
  static Future<bool> isSessionValid() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool('isLoggedIn') ?? false;
  }

  /// Login and save session
  static Future<LoginStatus> loginAndSaveSession({
    required String serverUrl,
    required String database,
    required String userLogin,
    required String password,
    bool autoLoadCompanies = true,
    bool otp = false,
    OdooClient? odooClient,
  }) async {
    // Validate inputs
    if (serverUrl.isEmpty || database.isEmpty || userLogin.isEmpty) {
      throw Exception('Invalid login parameters');
    }

    // Normalize server URL
    String normalizedUrl = normalizeServerUrl(serverUrl);

    // Connectivity checks
    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(normalizedUrl);
    } catch (_) {
      rethrow;
    }

    OdooClient client;
    if (!otp) {
      client = OdooClient(normalizedUrl);
    } else {
      client = odooClient!;
    }

    // Retry authentication on transient failures
    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        OdooSession odooSession;
        if (!otp) {
          odooSession = await _authenticateDetectingMfa(
            client,
            database,
            userLogin,
            password,
          );
          // A 2FA-enabled user gets a NEW client above (carrying the
          // pending-MFA session cookie) rather than mutating the existing
          // one, since OdooClient exposes no public session setter.
          client = OdooClient(client.baseURL, sessionId: odooSession);
        } else {
          odooSession = client.sessionId!;
        }
        int? selectedCompanyId;
        List<int> allowedCompanyIds = [];

        if (autoLoadCompanies) {
          try {
            final userInfo = await _fetchUserCompanies(
              client,
              odooSession.userId,
            );

            // Only override if company 1 is actually allowed, otherwise keep 1 as default.
            final fetchedAllowed =
                (userInfo['company_ids'] as List?)?.cast<int>() ?? [];

            if (fetchedAllowed.contains(3)) {
              selectedCompanyId = userInfo['company_id'];
              allowedCompanyIds = fetchedAllowed;
            } else {
              selectedCompanyId = userInfo['company_id'] ?? 1;
              allowedCompanyIds = fetchedAllowed.isNotEmpty
                  ? fetchedAllowed
                  : [userInfo['company_ids']];
            }
          } catch (_) {}
        }

        bool isStockUser = false;

        final sessionData = AppSessionData(
          odooSession: odooSession,
          password: password,
          serverUrl: normalizedUrl,
          database: database,
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
          selectedCompanyId: selectedCompanyId,

          //will be 1 in your forced case
          allowedCompanyIds: allowedCompanyIds,

          // will contain 1
          isStockUser: isStockUser,
          version: odooSession.serverVersion,
        );

        await sessionData.saveToPrefs();

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('lastServerUrl', normalizedUrl);
        await prefs.setString('lastDatabase', database);

        _client = client;
        _cachedSession = sessionData;
        _lastAuthTime = DateTime.now();

        // A new login may be into another database (e.g. one just
        // created) on the same server: what was learned about the previous
        // one -- which fields and modules it has -- must not be reused.
        // Logout and account switching already did this; a plain login
        // didn't.
        resetServerCaches();

        ConnectivityService.instance.setCurrentServerUrl(normalizedUrl);
        _onSessionUpdated?.call(sessionData);

        return LoginStatus.success;
      } catch (e) {
        if (e is MfaRequiredException) {
          return LoginStatus.twoFactorEnabled;
        }

        // Handle HTML response error
        if (e is FormatException && e.toString().contains('<html>')) {
          throw Exception(
            'Server returned HTML instead of JSON. Please check server URL and ensure Odoo is running.',
          );
        }

        // Checked before the generic credential-error branch below, since
        // Odoo's own "database has expired" rejection would otherwise be
        // swallowed by it (or by the catch-all `LoginStatus.failed` at the
        // bottom) and show as a plain wrong-credentials/wrong-database
        // message instead of the real reason.
        if (DatabaseExpiryService.looksLikeExpiryError(e.toString())) {
          return LoginStatus.databaseExpired;
        }

        // Don't retry credential errors
        if (e.toString().toLowerCase().contains('access denied') ||
            e.toString().toLowerCase().contains('wrong login/password') ||
            e.toString().toLowerCase().contains('invalid database')) {
          return LoginStatus.failed;
        }

        // Retry on connection errors
        if (attempt < _maxRetries && _isRetryableError(e)) {
          final delay = _baseDelay * attempt;
          await Future.delayed(delay);
          continue;
        }

        // Non-retryable error or exhausted retries
        if (e is NoInternetException || e is ServerUnreachableException) {
          rethrow;
        }
        return LoginStatus.failed;
      }
    }

    return LoginStatus.failed;
  }

  /// Authenticates like [OdooClient.authenticate], but detects a pending
  /// 2FA challenge deterministically instead of relying on the shape of
  /// whatever error `OdooSession.fromSessionInfo` happens to throw.
  ///
  /// Odoo's own `/web/session/authenticate` controller returns a *successful*
  /// JSON-RPC response of `{'uid': None}` when the password was correct but
  /// a second factor is still required — see
  /// `web/controllers/session.py::authenticate`. [OdooClient.authenticate]
  /// doesn't special-case that payload, so it crashes trying to parse a full
  /// session out of it. This does the same raw call, checks for that exact
  /// signal first, and only builds the session once a real one exists.
  static Future<OdooSession> _authenticateDetectingMfa(
    OdooClient client,
    String database,
    String login,
    String password,
  ) async {
    final uri = Uri.parse('${client.baseURL}/web/session/authenticate');
    final response = await http.post(
      uri,
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'jsonrpc': '2.0',
        'method': 'call',
        'params': {'db': database, 'login': login, 'password': password},
        'id': DateTime.now().microsecondsSinceEpoch,
      }),
    );

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;

    if (decoded['error'] != null) {
      throw OdooException(decoded['error']);
    }

    final result = decoded['result'];
    if (result is! Map || result['uid'] == null) {
      throw MfaRequiredException();
    }

    final sessionInfo = Map<String, dynamic>.from(result);
    var session = OdooSession.fromSessionInfo(sessionInfo);

    // The real session id lives in the Set-Cookie header, not the JSON
    // body — mirrors OdooClient's own private cookie handling.
    final setCookie = response.headers['set-cookie'];
    if (setCookie != null) {
      final lookForCommaExpression = RegExp(r'(?<=)(,)(?=[^;]+?=)');
      for (final cookieStr in setCookie.split(lookForCommaExpression)) {
        try {
          final cookie = Cookie.fromSetCookieValue(cookieStr);
          if (cookie.name == 'session_id') {
            session = session.updateSessionId(cookie.value);
          }
        } catch (_) {}
      }
    }

    return session;
  }

  /// Fetch user's company information from Odoo
  static Future<Map<String, dynamic>> _fetchUserCompanies(
    OdooClient client,
    int userId,
  ) async {
    try {
      final result = await client.callKw({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [userId],
          ['company_id', 'company_ids'],
        ],
        'kwargs': {},
      });

      if (result is List && result.isNotEmpty) {
        final userData = result[0];

        // Extract company_id (can be int or [id, name])
        int? companyId;
        if (userData['company_id'] is int) {
          companyId = userData['company_id'];
        } else if (userData['company_id'] is List &&
            userData['company_id'].isNotEmpty) {
          companyId = userData['company_id'][0];
        }

        // Extract company_ids
        List<int> companyIds = [];
        if (userData['company_ids'] is List) {
          companyIds = (userData['company_ids'] as List)
              .map((e) => e is int ? e : null)
              .whereType<int>()
              .toList();
        }

        return {'company_id': companyId, 'company_ids': companyIds};
      }

      return {};
    } catch (_) {
      return {};
    }
  }

  /// Check portal/FSM access using an isolated client that never touches
  /// _cachedSession or SharedPreferences. Safe to call before committing a
  /// new session (add account / switch account flows).
  ///
  /// Returns an error message string if access is denied, null if allowed.
  static Future<String?> checkUserAccess({
    required String serverUrl,
    required String database,
    required String username,
    required String password,
  }) async {
    String normalizedUrl = normalizeServerUrl(serverUrl);

    try {
      // Use a completely isolated client — never written to _cachedSession
      var client = OdooClient(normalizedUrl);
      final odooSession = await _authenticateDetectingMfa(
        client,
        database,
        username,
        password,
      );

      // _authenticateDetectingMfa returns the session but can't attach it
      // to `client` (OdooClient exposes no public session setter) — without
      // rebuilding the client here, every callKw below runs unauthenticated
      // and has_group() falsely comes back false for every account. Same
      // workaround used in loginAndSaveSession() above.
      client = OdooClient(client.baseURL, sessionId: odooSession);

      final userId = odooSession.userId;
      final serverVersion = odooSession.serverVersion;
      final majorVersion = _parseMajorVersionStatic(serverVersion);

      // Field Service module must be installed before checking its groups —
      // otherwise a missing module looks identical to a missing permission.
      //
      // Asked through [ModuleProbe], which answers for every user: Odoo
      // shows the module list to administrators only, and for a technician
      // the refused check used to fail open as "Odoo 17-19" -- on Odoo 20
      // the login then asked for `industry_fsm` groups that don't exist.
      // Fails open if the check itself fails (no connection, ...).
      Set<String> installed;
      try {
        installed = await ModuleProbe.installed(const [
          'industry_fsm',
          'planning_field_service',
          'hr_attendance',
        ], call: client.callKw);
      } catch (_) {
        installed = const {'industry_fsm', 'hr_attendance'};
      }

      // Odoo 20 has no `industry_fsm`: Field Service moved to the
      // Planning-based `planning_field_service`. That is still Field
      // Service, so it is accepted here (the task data then comes from
      // planning.slot — see FsmGateway) with its own access groups.
      final isFsmModuleInstalled = installed.contains('industry_fsm');
      final isPlanningFsm =
          !isFsmModuleInstalled && installed.contains('planning_field_service');
      if (!isFsmModuleInstalled && !isPlanningFsm) return _fsmMissingMessage;

      // HR Attendance is required for check-in/out on the task-based
      // (Odoo 17-19) dashboard — same check as checkCurrentSessionAccess,
      // but gating fresh sign-in too instead of only catching this on the
      // next app restart.
      if (!isPlanningFsm && !installed.contains('hr_attendance')) {
        return _attendanceMissingMessage;
      }

      // Null when membership couldn't be determined — see the detailed
      // note on the equivalent helper in checkCurrentSessionAccess for
      // why an indeterminate result must not deny access, and why both
      // `has_group` argument shapes are attempted (the signature changed
      // in Odoo 18).
      Future<bool?> hasGroup(String xmlId) async {
        final shapes = majorVersion >= 18
            ? [
                [userId, xmlId],
                [xmlId],
              ]
            : [
                [xmlId],
                [userId, xmlId],
              ];

        for (final args in shapes) {
          try {
            final result = await client.callKw({
              'model': 'res.users',
              'method': 'has_group',
              'args': args,
              'kwargs': {},
            });
            if (result is bool) return result;
          } catch (_) {
            // Fall through to the next shape.
          }
        }
        return null;
      }

      final isInternalUser = await hasGroup('base.group_user');
      if (isInternalUser == false) {
        return 'Access Denied: Your account is a portal user and does not have '
            'access to this application. Please contact your administrator.';
      }

      final isFsmUser = await hasGroup(
        isPlanningFsm
            ? 'planning.group_planning_user'
            : 'industry_fsm.group_fsm_user',
      );
      final isFsmManager = await hasGroup(
        isPlanningFsm
            ? 'planning.group_planning_manager'
            : 'industry_fsm.group_fsm_manager',
      );
      if (isFsmUser == false && isFsmManager == false) {
        return 'Access Denied: Your account does not have Field Service access. '
            'Please contact your administrator to grant the required permissions.';
      }

      return null;
    } catch (e) {
      // Propagate real auth failures so callers can show correct errors
      if (e is MfaRequiredException) {
        rethrow;
      }
      final msg = e.toString();
      if (msg.toLowerCase().contains('access denied') ||
          msg.toLowerCase().contains('wrong login/password') ||
          msg.toLowerCase().contains('invalid login')) {
        rethrow;
      }

      // On unexpected errors, fail-open to avoid locking out valid users
      return null;
    }
  }

  /// Returns the first number in [serverVersion] (for example 17 from `17.0` or 18 from
  /// `saas~18.1`), or 0 when there is none.
  static int _parseMajorVersionStatic(String serverVersion) {
    final match = RegExp(r'\d+').firstMatch(serverVersion);
    if (match != null) return int.tryParse(match.group(0)!) ?? 0;
    return 0;
  }

  /// The connected server's major Odoo version (17, 18, 19, ...), parsed
  /// from the active session's `server_version`. Returns 0 when there's no
  /// active session or the version string can't be parsed -- callers should
  /// treat that as "unknown", not as a specific version.
  static Future<int> getServerMajorVersion() async {
    final session = await getCurrentSession();

    // `session.odooSession.serverVersion`, not `session.version`: the
    // latter is left null by some of the AppSessionData construction
    // paths above (e.g. the re-authenticate path around line 225), while
    // the OdooSession itself always carries the version it actually
    // authenticated against.
    final version = session?.odooSession.serverVersion;
    if (version == null || version.isEmpty) return 0;
    return _parseMajorVersionStatic(version);
  }

  /// Whether the connected server's `project.task` model has the
  /// `has_template_ancestor` field — part of a newer Odoo task-templates
  /// feature that plain Odoo 17 (and earlier) doesn't have. Checked once (see
  /// [hasProjectTaskField]) and cached for the life of the session.
  ///
  /// Every domain/fields filter that touches this field used to guess at
  /// its presence by pattern-matching `session.version` — several
  /// different, mutually-contradictory thresholds across different files
  /// (`.contains('19')` in some, `!.contains('17') && !.contains('18')` in
  /// others). On a plain Odoo 17 server the second form still included the
  /// field, and unlike an ordinary unmatched filter, a genuinely unknown
  /// field name fails the ENTIRE search RPC server-side — "Invalid field
  /// project.task.has_template_ancestor" — not just this one filter. A
  /// real feature-detection call replaces every one of those guesses.
  ///
  /// [strict] for counts and lists (see [hasProjectTaskField]): guessing
  /// "no" there counts template tasks the other side leaves out.
  static Future<bool> hasTaskTemplateAncestorField({bool strict = false}) =>
      hasProjectTaskField('has_template_ancestor', strict: strict);

  /// Whether this server's `project.task` has the `fsm_done` field
  /// (Odoo 16/17; some 18/19 builds drop it in favour of `stage_id.fold`).
  ///
  /// Used to keep "Open"/"Closed" task filtering consistent with how the
  /// dashboard's own Active/Completed counts are computed
  /// (task_stats_service.dart) -- those counts use `fsm_done` (falling
  /// back to `stage_id.fold`), whereas task filtering used to match on
  /// `stage_id.name ilike 'done'/'complete'/'cancel'` instead. The two
  /// don't agree in general -- a stage literally named "Cancelled" matches
  /// the name pattern regardless of its `fsm_done` value, so tapping the
  /// dashboard's "Completed" tile could land on a filtered list with a
  /// different count than the tile just showed.
  static Future<bool> hasFsmDoneField() => hasProjectTaskField('fsm_done');

  /// Message returned when no Field Service module (`industry_fsm` or
  /// `planning_field_service`) is installed on the server.
  static const String _fsmMissingMessage =
      'Module Missing: The "Field Service" app is not installed on the '
      'server.\n\n'
      'Required module (technical name):\n'
      '• industry_fsm — Odoo 17 to 19\n'
      '• planning_field_service — Odoo 20\n\n'
      'Please ask your administrator to install it.';

  /// Message returned when the Attendances module (`hr_attendance`) is not installed.
  static const String _attendanceMissingMessage =
      'Module Missing: The "Attendances" app is not installed on the '
      'server.\n\n'
      'Required module (technical name): hr_attendance\n\n'
      'Please ask your administrator to install it.';

  /// Verifies that the user behind the CURRENTLY SAVED session has internal
  /// (non-portal) access plus the required Field Service groups/modules.
  ///
  /// Unlike [checkUserAccess], this needs no credentials and never
  /// re-authenticates — it works off whichever session is already active,
  /// via [safeCallKwWithoutCompany]. That matters because every path that
  /// can result in an authenticated session has to run this same check
  /// (password login, 2FA, account switch, and a cold-start session
  /// restore), and password + 2FA are the only two of those that even have
  /// credentials on hand. Re-authenticating with username/password on an
  /// account that has 2FA enabled would immediately re-trigger the TOTP
  /// challenge instead of confirming access, so this reads group
  /// membership off the live session instead of logging in a second time.
  ///
  /// Returns null when access is fine, or a user-facing error message
  /// (the same "Module Missing:" / "Access Denied:" shapes [checkUserAccess]
  /// uses, so callers can share one dialog-selection helper).
  ///
  /// Verifies the Field Service module (and, on Odoo 17-19, Attendances) is
  /// installed, then the internal-user and Field Service user/manager groups.
  /// Fails open: returns null when anything cannot be determined, and a
  /// user-facing message only for a missing module or a definite denial.
  static Future<String?> checkCurrentSessionAccess() async {
    try {
      final session = await getCurrentSession();
      if (session == null) return 'Session not found. Please try again.';

      final int userId = session.userId;
      final int majorVersion = _parseMajorVersionStatic(session.version ?? '');

      // All three module checks in one round trip instead of up to three
      // sequential ones (this used to be the single biggest contributor
      // to how long the cold-start / resume check took).
      bool hasFsm = true;
      bool isPlanningFsm = false;
      bool hasAttendance = true;
      try {
        // For every user, not only administrators -- see ModuleProbe.
        final installedNames = await ModuleProbe.installed(const [
          'industry_fsm',
          'planning_field_service',
          'hr_attendance',
        ]);
        hasFsm = installedNames.contains('industry_fsm');

        // Odoo 20: Field Service is `planning_field_service` (Planning),
        // not `industry_fsm` — see FsmGateway.
        isPlanningFsm = !hasFsm && installedNames.contains('planning_field_service');
        hasAttendance = installedNames.contains('hr_attendance');
      } catch (_) {
        // Fail-open: if the check itself fails, fall through to the
        // group check rather than block a valid session on a diagnostic
        // RPC hiccup. Defaults above already represent "assume installed".
      }

      // Field Service module must be installed before checking its groups
      // — otherwise a missing module looks identical to a missing
      // permission.
      if (!hasFsm && !isPlanningFsm) return _fsmMissingMessage;

      // HR Attendance is required for check-in/out on the task-based
      // (Odoo 17-19) dashboard. The Odoo 20 dashboard simply hides the
      // check-in card when it isn't installed.
      if (!isPlanningFsm && !hasAttendance) {
        return _attendanceMissingMessage;
      }

      // Returns true/false for a definitive answer from the server, or
      // **null when membership could not be determined** (transport error,
      // expired session, an argument shape the server rejects, …).
      //
      // The null case matters: this used to return `false` on any
      // exception, which callers below could not tell apart from "the
      // server said no". A single failed diagnostic RPC therefore surfaced
      // to the user as a definitive "your account is a portal user",
      // locking out accounts that actually had access. Only a real `false`
      // from the server may deny access now — matching how
      // `moduleInstalled` above already fails open.
      //
      // `has_group`'s signature changed in Odoo 18: it was `@api.model`
      // (called with just the xmlid) up to 17, and is a record method
      // guarded by `ensure_one()` from 18 on (so it needs `[[uid], xmlid]`
      // and raises "Expected singleton" without it). Rather than trust a
      // version string that may be absent or shaped like `saas~18.1+e`,
      // try the shape the reported version implies and fall back to the
      // other one — a wrong guess then costs an extra RPC instead of a
      // bogus lockout.
      Future<bool?> hasGroup(String xmlId) async {
        final shapes = majorVersion >= 18
            ? [
                [userId, xmlId],
                [xmlId],
              ]
            : [
                [xmlId],
                [userId, xmlId],
              ];

        for (final args in shapes) {
          try {
            final result = await safeCallKwWithoutCompany({
              'model': 'res.users',
              'method': 'has_group',
              'args': args,
              'kwargs': {},
            });
            if (result is bool) return result;

            // A non-bool reply is not an answer — try the other shape.
          } catch (_) {
            // Fall through to the next shape.
          }
        }
        return null;
      }

      // All three group checks fired together instead of one after
      // another — none of them depends on another's result, only the
      // decisions below do.
      final groupResults = await Future.wait([
        // 1. Internal user (blocks portal/public accounts).
        hasGroup('base.group_user'),
        // 2. Field Service user/manager.
        hasGroup(
          isPlanningFsm
              ? 'planning.group_planning_user'
              : 'industry_fsm.group_fsm_user',
        ),
        hasGroup(
          isPlanningFsm
              ? 'planning.group_planning_manager'
              : 'industry_fsm.group_fsm_manager',
        ),
      ]);
      final isInternalUser = groupResults[0];
      final isFsmUser = groupResults[1];
      final isFsmManager = groupResults[2];

      // Only an explicit `false` denies access; an indeterminate result
      // falls through so a diagnostic failure can't masquerade as a
      // portal account.
      if (isInternalUser == false) {
        return 'Access Denied: Your account is a portal user and does not have '
            'access to this application. Please contact your administrator.';
      }

      // Denied only when the server definitively reports the user in
      // neither group.
      if (isFsmUser == false && isFsmManager == false) {
        return 'Access Denied: Your account does not have Field Service access. '
            'Please contact your administrator to grant the required permissions.';
      }

      return null;
    } catch (_) {
      // Fail-open: on unexpected errors allow access to avoid locking out
      // a valid user over a diagnostic call failing.
      return null;
    }
  }

  /// Authenticate without saving (for account switching)
  static Future<AppSessionData?> authenticate({
    required String serverUrl,
    required String database,
    required String username,
    required String password,
  }) async {
    if (serverUrl.isEmpty || database.isEmpty || username.isEmpty) {
      throw Exception('Invalid authentication parameters');
    }

    if (password.isEmpty) {
      throw Exception('Empty password - account needs re-authentication');
    }

    // Normalize server URL
    String normalizedUrl = normalizeServerUrl(serverUrl);

    await ConnectivityService.instance.ensureInternetOrThrow();
    await ConnectivityService.instance.ensureServerReachable(normalizedUrl);

    final client = OdooClient(normalizedUrl);

    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        final odooSession = await _authenticateDetectingMfa(
          client,
          database,
          username,
          password,
        );

        final sessionData = AppSessionData(
          odooSession: odooSession,
          password: password,
          serverUrl: normalizedUrl,
          database: database,
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
          version: odooSession.serverVersion,
        );

        _cachedSession = sessionData;

        // `client` here has no session attached yet -- `OdooClient`
        // exposes no public session setter, so the session-carrying
        // client has to be rebuilt (same workaround as
        // `checkUserAccess`/`loginAndSaveSession`). Without this,
        // `_client`/`_lastAuthTime` are left pointing at whichever
        // account was previously active, and `getClientEnsured()` would
        // happily reuse that STALE client (and its session cookie) for
        // up to 5 minutes for any RPC made before a later
        // `updateSession()` call finally clears it -- e.g. exactly the
        // `getAllowedCompaniesList()` call right after this returns in
        // the "Add Account" flow.
        _client = OdooClient(normalizedUrl, sessionId: odooSession);
        _lastAuthTime = DateTime.now();

        ConnectivityService.instance.setCurrentServerUrl(normalizedUrl);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('lastServerUrl', normalizedUrl);
        await prefs.setString('lastDatabase', database);

        return sessionData;
      } catch (e) {
        if (e is FormatException && e.toString().contains('<html>')) {
          throw Exception(
            'Server returned HTML instead of JSON. Please check server URL.',
          );
        }

        if (e.toString().toLowerCase().contains('access denied') ||
            e.toString().toLowerCase().contains('wrong login/password')) {
          throw e;
        }

        if (attempt < _maxRetries && _isRetryableError(e)) {
          final delay = _baseDelay * attempt;
          await Future.delayed(delay);
          continue;
        }

        throw e;
      }
    }

    throw Exception('Authentication failed after $_maxRetries attempts');
  }

  /// Update current session (for account switching)
  static Future<void> updateSession(AppSessionData newSession) async {
    _cachedSession = newSession;
    await newSession.saveToPrefs();

    // Clear client to force re-authentication
    _client = null;
    _lastAuthTime = null;

    // A switched-to account can be on an entirely different server (and
    // Odoo version), so a field-existence check cached for the previous
    // account can't be trusted for this one.
    resetServerCaches();

    ConnectivityService.instance.setCurrentServerUrl(newSession.serverUrl);
    _onSessionUpdated?.call(newSession);
  }

  /// Refresh expired session by re-authenticating
  static Future<bool> refreshSession() async {
    // Prevent concurrent refresh attempts
    if (_isRefreshing) {
      await Future.delayed(const Duration(milliseconds: 500));
      return await isSessionValid();
    }

    _isRefreshing = true;
    try {
      final session = await getCurrentSession();

      if (session == null) {
        throw StateError('No Odoo session available. Please login.');
      }

      try {
        await ConnectivityService.instance.ensureInternetOrThrow();
        await ConnectivityService.instance.ensureServerReachable(
          session.serverUrl,
        );

        final client = OdooClient(session.serverUrl);
        final newOdooSession = await client.authenticate(
          session.database,
          session.userLogin,
          session.password,
        );

        _client = client;

        final refreshedSession = session.copyWith(
          odooSession: newOdooSession,
          expiresAt: DateTime.now().add(const Duration(hours: 24)),
        );

        _cachedSession = refreshedSession;
        _lastAuthTime = DateTime.now();
        await refreshedSession.saveToPrefs();
        _onSessionUpdated?.call(refreshedSession);

        ConnectivityService.instance.setCurrentServerUrl(
          refreshedSession.serverUrl,
        );

        return true;
      } on NoInternetException catch (_) {
        return false;
      } on ServerUnreachableException catch (_) {
        return false;
      }
    } finally {
      _isRefreshing = false;
    }
  }

  /// Get authenticated client (nullable version)
  static Future<OdooClient?> getClient() async {
    try {
      return await getClientEnsured();
    } catch (_) {
      return null;
    }
  }

  /// Get authenticated client (throws on error)
  /// Reuses existing client when valid, only re-authenticates when necessary
  static Future<OdooClient> getClientEnsured() async {
    final session = await getCurrentSession();
    if (session == null) {
      throw StateError('No Odoo session available. Please login.');
    }

    // Check if session is expired
    if (session.isExpired) {
      final refreshed = await refreshSession();
      if (!refreshed) {
        if (_client == null) {
          _client = OdooClient(session.serverUrl);
        }
        return _client!;
      }
    }

    // Reuse existing client if valid
    if (_client != null &&
        _lastAuthTime != null &&
        DateTime.now().difference(_lastAuthTime!) <
            _sessionCacheValidDuration) {
      return _client!;
    }

    // Create new authenticated client
    try {
      await ConnectivityService.instance.ensureInternetOrThrow();
      await ConnectivityService.instance.ensureServerReachable(
        session.serverUrl,
      );

      OdooClient client;
      final saved = await AppSessionData.fromPrefs();
      if (saved != null) {
        client = OdooClient(session.serverUrl, sessionId: session.odooSession);
      } else {
        client = OdooClient(session.serverUrl);

        // Retry authentication on transient failures
        for (int attempt = 1; attempt <= _maxRetries; attempt++) {
          try {
            await client.authenticate(
              session.database,
              session.userLogin,
              session.password,
            );
            break;
          } catch (e) {
            if (attempt >= _maxRetries || !_isRetryableError(e)) rethrow;
            final delay = _baseDelay * attempt;
            await Future.delayed(delay);
          }
        }
      }

      _client = client;
      _lastAuthTime = DateTime.now();

      // Update session expiry
      final updatedSession = session.copyWith(
        expiresAt: DateTime.now().add(const Duration(hours: 24)),
      );
      _cachedSession = updatedSession;
      await updatedSession.saveToPrefs();

      return client;
    } on NoInternetException catch (_) {
      final client = OdooClient(session.serverUrl);
      _client = client;
      return client;
    } on ServerUnreachableException catch (_) {
      final client = OdooClient(session.serverUrl);
      _client = client;
      return client;
    }
  }

  /// ORM methods that only read, so repeating one is always safe. Anything
  /// else (create / write / unlink / action_*) might already have been applied
  /// by the time a proxy answers with an error page, so it is never replayed
  /// automatically.
  static const Set<String> _readOnlyMethods = {
    'search_read',
    'search_count',
    'search',
    'read',
    'read_group',
    'web_search_read',
    'web_read',
    'web_read_group',
    'fields_get',
    'name_search',
    'name_get',
    'has_group',
    'check_access_rights',
    'check_access_rule',
  };

  /// Whether [payload]'s ORM method only reads data, so repeating it is safe.
  static bool _isReadOnlyCall(Map<String, dynamic> payload) =>
      _readOnlyMethods.contains(payload['method']);

  /// Pauses before each re-attempt of a call whose reply was an HTML page.
  static const List<Duration> _htmlRetryDelays = [
    Duration(milliseconds: 400),
    Duration(milliseconds: 1200),
  ];

  /// Execute action with auto session refresh on auth errors.
  ///
  /// [idempotent] marks a call that is safe to repeat (a read). Only those are
  /// re-attempted when the server replies with an HTML page instead of
  /// JSON -- see [_recoverFromHtmlReply].
  static Future<T> callWithSession<T>(
    Future<T> Function(OdooClient client) action, {
    bool idempotent = false,
  }) async {
    final client = await getClientEnsured();

    try {
      return OdooBinaryNormalizer.normalize(await action(client)) as T;
    } catch (e) {
      // Don't retry on connectivity issues
      if (e is NoInternetException || e is ServerUnreachableException) {
        rethrow;
      }

      // The server (or something in front of it) answered with a web page.
      final html = NonJsonResponseException.tryFrom(e);
      if (html != null) {
        return _recoverFromHtmlReply<T>(action, html, idempotent: idempotent);
      }

      // Retry once on auth errors
      if (isAuthError(e)) {
        final refreshed = await refreshSession();
        if (refreshed) {
          final newClient = await getClientEnsured();
          return OdooBinaryNormalizer.normalize(await action(newClient)) as T;
        } else {}
      }

      rethrow;
    }
  }

  /// `odoo_rpc` blindly JSON-decodes every reply, so an HTML page -- a proxy's
  /// 502/504, Odoo's own 500 page, a login redirect for a dead session --
  /// reaches callers as `FormatException: Unexpected character ...
  /// <!DOCTYPE html>`, and none of the retry/refresh paths recognised it.
  ///
  /// For a read: wait and try again (the usual cause is a momentary blip), and
  /// on the last attempt re-authenticate first in case the session cookie is
  /// what the server rejected. Writes are never replayed. Whatever happens, the
  /// caller gets a [NonJsonResponseException] with a readable message instead
  /// of the raw decode error.
  static Future<T> _recoverFromHtmlReply<T>(
    Future<T> Function(OdooClient client) action,
    NonJsonResponseException first, {
    required bool idempotent,
  }) async {
    if (!idempotent) throw first;

    NonJsonResponseException last = first;
    for (var i = 0; i < _htmlRetryDelays.length; i++) {
      await Future.delayed(_htmlRetryDelays[i]);
      try {
        // Last attempt: the first retry may just have hit the same hiccup, so
        // rule out a stale session cookie before giving up.
        if (i == _htmlRetryDelays.length - 1) await refreshSession();
        final retryClient = await getClientEnsured();
        return OdooBinaryNormalizer.normalize(await action(retryClient)) as T;
      } catch (e) {
        final html = NonJsonResponseException.tryFrom(e);
        if (html == null) rethrow;
        last = html;
      }
    }
    throw last;
  }

  /// Safe wrapper for callKw with automatic company context injection
  /// This is the recommended method for all RPC calls to ensure proper multi-company support
  static Future<dynamic> safeCallKw(Map<String, dynamic> payload) {
    return callKwWithCompany(payload);
  }

  /// Safe wrapper for callKw WITHOUT company context injection
  /// Use this only for system-level calls that should not be company-filtered
  /// (e.g., fetching company list, user authentication, etc.)
  static Future<dynamic> safeCallKwWithoutCompany(
    Map<String, dynamic> payload,
  ) {
    return callWithSession(
      (client) => client.callKw(payload),
      idempotent: _isReadOnlyCall(payload),
    );
  }

  /// Safe wrapper for callRPC
  static Future<dynamic> safeCallRPC(
    String path,
    String method,
    Map<String, dynamic> args,
  ) {
    return callWithSession((client) => client.callRPC(path, method, args));
  }

  /// Fetch the list of allowed companies (id, name) for the current user.
  /// This performs:
  /// 1) Read user's company_ids
  /// 2) search_read on res.company for id, name
  static Future<List<Map<String, dynamic>>> getAllowedCompaniesList() async {
    try {
      final client = await getClientEnsured();
      final session = await getCurrentSession();
      if (session == null) return [];

      // 1) Get the allowed company IDs from the user record
      final info = await _fetchUserCompanies(client, session.userId);
      final ids = (info['company_ids'] as List?)?.cast<int>() ?? [];

      if (ids.isEmpty) {
        // Fallback to current company if allowed list is empty
        final currentId = info['company_id'] as int?;
        if (currentId != null) {
          ids.add(currentId);
        } else {
          return [];
        }
      }

      // 2) Fetch details for ONLY those specific IDs
      final companiesRes = await safeCallKwWithoutCompany({
        'model': 'res.company',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'order': 'name asc',
        },
      });

      if (companiesRes is List) {
        return companiesRes.cast<Map<String, dynamic>>();
      }
      return [];
    } catch (_) {
      return [];
    }
  }

  /// Convenience helper to retrieve companies and the currently selected company id
  /// for populating dropdowns.
  /// Returns a map: { 'companies': List<Map<String,dynamic>>, 'selectedCompanyId': int? }
  static Future<Map<String, dynamic>> getCompaniesForDropdown() async {
    final companies = await getAllowedCompaniesList();
    final selectedId = await getSelectedCompanyId();
    return {'companies': companies, 'selectedCompanyId': selectedId};
  }

  /// Make authenticated HTTP request with retry logic
  Future<http.Response> makeAuthenticatedRequest(
    String url, {
    Map<String, dynamic>? body,
  }) async {
    final session = await getCurrentSession();
    if (session == null) {
      throw Exception('No active Odoo session');
    }

    final headers = {
      'Cookie': 'session_id=${session.sessionId}',
      'Content-Type': 'application/json',
      'Accept':
          'application/pdf,application/octet-stream,application/json;q=0.9,*/*;q=0.8',
      'X-Requested-With': 'XMLHttpRequest',
      'Referer': '${session.serverUrl}/web',
      'User-Agent': 'Mozilla/5.0 (Linux; Android) FlutterApp/1.0',
    };

    http.Response? lastResponse;
    for (int attempt = 1; attempt <= _maxRetries; attempt++) {
      try {
        final uri = Uri.parse(url);
        final future = body != null
            ? http.post(uri, headers: headers, body: jsonEncode(body))
            : http.get(uri, headers: headers);
        final response = await future.timeout(const Duration(seconds: 20));

        // Check for HTML response (session expired)
        final contentType = response.headers['content-type'] ?? '';
        final isHtml =
            contentType.contains('text/html') ||
            (response.bodyBytes.isNotEmpty &&
                String.fromCharCodes(
                  response.bodyBytes.take(64),
                ).toLowerCase().contains('<!doctype html'));

        if (isHtml && attempt < _maxRetries) {
          await refreshSession();
          final delay = _baseDelay * attempt;
          await Future.delayed(delay);
          continue;
        }

        // Retry on server errors
        if ([502, 503, 504].contains(response.statusCode) &&
            attempt < _maxRetries) {
          lastResponse = response;
          final delay = _baseDelay * attempt;
          await Future.delayed(delay);
          continue;
        }

        return response;
      } catch (e) {
        if (attempt >= _maxRetries || !_isRetryableError(e)) rethrow;
        final delay = _baseDelay * attempt;
        await Future.delayed(delay);
      }
    }

    if (lastResponse != null) return lastResponse;
    throw Exception('Request to $url failed after $_maxRetries attempts');
  }

  /// Get selected company ID from current session or preferences
  static Future<int?> getSelectedCompanyId() async {
    // First check if we have it in the cached session
    final session = await getCurrentSession();
    if (session?.companyId != null) {
      return session!.companyId;
    }

    // Fallback to reading from preferences directly
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('selected_company_id');
    } catch (_) {
      return null;
    }
  }

  /// Odoo's web client works in ONE company unless the user ticks more in the
  /// company switcher. The app follows the same rule: its requests carry only
  /// the active company, unless the user deliberately chose several in the
  /// company picker (recorded by this flag). Without it, "allowed companies"
  /// used to default to ALL of the user's companies, so counts and lists
  /// included other companies' records that Odoo's own screens don't show.
  static const String customCompanySelectionKey = 'custom_allowed_company_ids';

  /// The companies the user deliberately ticked together in the company
  /// picker. Kept under its own key, written only by that choice: the
  /// session/login code rewrites `selected_allowed_company_ids` with its own
  /// list whenever it refreshes, which is why a multi-selection used to fall
  /// back to the default after a restart.
  static Future<List<int>> getCustomAllowedCompanyIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(customCompanySelectionKey) ?? const [])
          .map((e) => int.tryParse(e) ?? -1)
          .where((e) => e > 0)
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Whether the user deliberately selected several companies in the company picker.
  static Future<bool> hasCustomCompanySelection() async =>
      (await getCustomAllowedCompanyIds()).isNotEmpty;

  /// Remembers [ids] as the user's multi-company choice, or forgets it when
  /// nothing besides the [active] company is ticked.
  static Future<void> saveCustomAllowedCompanyIds(
    List<int> ids, {
    int? active,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final unique = <int>{...ids}.toList();
      if (unique.toSet().difference({?active}).isEmpty) {
        await prefs.remove(customCompanySelectionKey);
      } else {
        await prefs.setStringList(
          customCompanySelectionKey,
          unique.map((e) => e.toString()).toList(),
        );
      }
    } catch (_) {}
  }

  /// The `allowed_company_ids` a request sends: [selected] first (Odoo's
  /// active company is the first entry), then the other [allowed] ones,
  /// without duplicates.
  static List<int> allowedContext(int selected, List<int>? allowed) =>
      <int>{selected, ...?allowed}.toList();

  /// The companies a request should be scoped to: just [selected] (the
  /// active company) unless the user picked several on purpose.
  static Future<List<int>> effectiveAllowedCompanyIds({
    required int? selected,
    required List<int> stored,
  }) async {
    if (selected == null) return stored;
    final custom = await getCustomAllowedCompanyIds();
    if (custom.isEmpty) return [selected];
    return custom.contains(selected) ? custom : [...custom, selected];
  }

  /// Get selected allowed company IDs from current session or preferences
  static Future<List<int>> getSelectedAllowedCompanyIds() async {
    // First check if we have it in the cached session
    final session = await getCurrentSession();
    if (session != null && session.allowedCompanyIds.isNotEmpty) {
      return session.allowedCompanyIds;
    }

    // Fallback to reading from preferences directly
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList('selected_allowed_company_ids') ?? [];
      return raw.map((e) => int.tryParse(e) ?? -1).where((e) => e > 0).toList();
    } catch (_) {
      return [];
    }
  }

  /// Update company selection in current session
  static Future<void> updateCompanySelection({
    required int companyId,
    required List<int> allowedCompanyIds,
  }) async {
    final session = await getCurrentSession();
    if (session == null) {
      return;
    }

    // Ensure selected company is in allowed companies
    List<int> finalAllowedIds = [...allowedCompanyIds];
    if (!finalAllowedIds.contains(companyId)) {
      finalAllowedIds.add(companyId);
    }

    // Update session with new company info
    final updatedSession = session.copyWith(
      selectedCompanyId: companyId,
      allowedCompanyIds: finalAllowedIds,
    );

    _cachedSession = updatedSession;
    await updatedSession.saveToPrefs();

    _onSessionUpdated?.call(updatedSession);
  }

  /// Clear company selection from session
  static Future<void> clearCompanySelection() async {
    final session = await getCurrentSession();
    if (session == null) return;

    final updatedSession = session.copyWith(
      selectedCompanyId: null,
      allowedCompanyIds: [],
    );

    _cachedSession = updatedSession;
    await updatedSession.saveToPrefs();

    _onSessionUpdated?.call(updatedSession);
  }

  /// Call Odoo method with company context
  /// Automatically injects company_id and allowed_company_ids into the request context
  static Future<dynamic> callKwWithCompany(
    Map<String, dynamic> payload, {
    int? companyId,
    List<int>? allowedCompanyIds,
  }) async {
    final map = Map<String, dynamic>.from(payload);

    Map<String, dynamic> kwargs = {};
    final rawKwargs = map['kwargs'];
    if (rawKwargs is Map) {
      kwargs = rawKwargs.map((key, value) => MapEntry(key.toString(), value));
    }

    Map<String, dynamic> ctx = {};
    final rawCtx = kwargs['context'];
    if (rawCtx is Map) {
      ctx = rawCtx.map((key, value) => MapEntry(key.toString(), value));
    }

    // Get company info from parameters, session, or preferences (in that order)
    int? selectedCompany = companyId;
    List<int>? allowed = allowedCompanyIds;

    if (selectedCompany == null || allowed == null) {
      final session = await getCurrentSession();
      selectedCompany ??= session?.companyId ?? await getSelectedCompanyId();
      if (allowed == null) {
        final stored = session?.allowedCompanyIds.isNotEmpty == true
            ? session!.allowedCompanyIds
            : await getSelectedAllowedCompanyIds();
        allowed = await effectiveAllowedCompanyIds(
          selected: selectedCompany,
          stored: stored,
        );
      }
    }

    if (selectedCompany != null) {
      ctx['company_id'] = selectedCompany;

      // Odoo derives `env.company` from `allowed_company_ids[0]` (the
      // `company_id` context key is ignored), so the selected company must
      // come first -- as in mobo_CRM. It used to be appended at the end:
      // with several companies ticked, records were created in (and
      // company-dependent reads used) whichever company happened to be
      // first in the list instead of the one chosen in the switcher.
      ctx['allowed_company_ids'] = allowedContext(selectedCompany, allowed);
    }

    kwargs['context'] = ctx;
    map['kwargs'] = kwargs;

    return callWithSession(
      (client) => client.callKw(map),
      idempotent: _isReadOnlyCall(map),
    );
  }

  /// Logout and clear session
  static Future<void> logout() async {
    // Clear password from secure storage
    final session = _cachedSession ?? await getCurrentSession();
    if (session?.userId != null) {
      await SecureStorageService.instance.deletePassword(
        'session_password_${session!.userId}',
      );
    }

    _client = null;
    _cachedSession = null;
    _isRefreshing = false;
    _lastAuthTime = null;

    // Also wipes the in-memory dropdown + model-metadata caches, which
    // the settings-screen logout path (a bare `prefs.clear()`) never
    // touched — they would otherwise survive into the next login in the
    // same process.
    await clearAccountScopedState();

    ConnectivityService.instance.setCurrentServerUrl(null);

    final prefs = await SharedPreferences.getInstance();

    // Only remove session-related keys to preserve app settings
    for (final key in accountScopedPrefKeys) {
      await prefs.remove(key);
    }
    await SecureStorageService.instance.deleteSessionId();

    _onSessionCleared?.call();
  }

  /// Preference keys that belong to ONE logged-in account and must never
  /// outlive it.
  ///
  /// The last four used to survive both logout and account switching, which
  /// let one database's state act on another:
  ///  * `pending_company_id` takes top precedence in CompanyProvider and is
  ///    written straight to `res.users.company_id`, guarded only by a
  ///    numeric "is this id in the allowed list" check — and ids like 1/2/3
  ///    exist in nearly every database, so a leftover id from database A
  ///    passes that check in database B and updates the wrong user record.
  ///  * the two `user_profile_pending_*` maps are queued offline profile
  ///    edits that get replayed by `res.users`/`res.partner` writes on the
  ///    next connectivity change — into whichever account is active then.
  ///  * `user_profile` is the cached identity (name, avatar, phone) shown
  ///    before the network fetch returns, so it rendered the previous
  ///    account's details under the new one.
  ///  * `user_profile_hr_fields` caches which HR fields this server's
  ///    `res.users` actually exposes (job_title, work_phone, private
  ///    address -- these differ across Odoo 17/18/19). It's a per-server
  ///    fact, so a value cached for one database must not leak into a
  ///    session against a different one.
  static const List<String> accountScopedPrefKeys = [
    'sessionId',
    'userLogin',
    'database',
    'serverUrl',
    'userId',
    'expiresAt',
    'isLoggedIn',
    'selected_company_id',
    'selected_allowed_company_ids',
    customCompanySelectionKey,
    'pending_company_id',
    'user_profile',
    'user_profile_pending_users',
    'user_profile_pending_partner',
    'user_profile_hr_fields',
  ];

  /// When [recheckServer] last ran, used to collapse bursts of calls into one.
  static DateTime? _lastRecheck;

  /// Forgets what the server HAS -- its modules and fields -- so the next
  /// request asks it again. Pull-to-refresh and Retry call this before they
  /// reload.
  ///
  /// Those answers are remembered for the session so every screen doesn't
  /// ask again, but installing a module in Odoo changes them while the app is
  /// open: Project Planning (`project_forecast`) adds Project and Task to a
  /// shift, and with it Project Forecast - Field Service - Sale brings Field
  /// Service timesheets. The Shift, Task and Timesheet pages kept saying the
  /// module was missing, even after a pull-to-refresh, until a restart.
  ///
  /// Only the server's capabilities are forgotten -- not the session, the
  /// company or which Odoo series this is (Field Service on tasks or on
  /// shifts). No request is made here. Calls within a couple of seconds of
  /// each other (the Dashboard refreshes three things at once) count once.
  static void recheckServer() {
    final now = DateTime.now();
    final last = _lastRecheck;
    if (last != null && now.difference(last) < const Duration(seconds: 2)) {
      return;
    }
    _lastRecheck = now;
    ModuleProbe.reset();
    _projectTaskFieldExists.clear();
    FsmGateway.forgetServerFields();
    TimesheetAvailabilityService.forget();
    PlanningFsmService.reset();
    OdooMetadataService.reset();
  }

  /// Forgets everything learned about the connected server and database --
  /// which fields and modules it has, its Field Service project -- so the
  /// next login, whatever database it is, is asked afresh.
  static void resetServerCaches() {
    _lastRecheck = null;
    ModuleProbe.reset();
    FsmGateway.reset();
    TimesheetAvailabilityService.reset();
    // The company's Field Service project (Odoo 20) is per company, per
    // database -- never carried into another account.
    PlanningFsmService.reset();
    // The company's country, which the geocoder falls back to for a
    // customer without one -- per company, per database.
    CompanyCountryService.reset();
    _projectTaskFieldExists.clear();
    OdooMetadataService.reset();
  }

  /// Drops every trace of the outgoing account that isn't the session
  /// itself — call before activating a different account (the session keys
  /// are overwritten by the incoming account's own save).
  ///
  /// Account switching previously cleared none of this, so the switch
  /// carried the previous database's cached lists, queued writes and
  /// company selection into the new one.
  static Future<void> clearAccountScopedState() async {
    resetServerCaches();

    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in const [
        'pending_company_id',
        // The companies ticked in the switcher belong to the outgoing
        // account: kept, their ids (1, 2, 3 exist in every database) were
        // sent as `allowed_company_ids` for the next account -- Odoo then
        // refuses the request, or it runs in companies the user never
        // picked. The new account starts with only its own company, like
        // mobo_CRM starting over for every new session.
        customCompanySelectionKey,
        'user_profile',
        'user_profile_pending_users',
        'user_profile_pending_partner',
        'user_profile_hr_fields',
      ]) {
        await prefs.remove(key);
      }

      // Picker lists (projects, customers, employees...) are no longer
      // cached — they are read live — but earlier versions saved them on
      // the device under `dd_*` keys. Remove what they left behind so a
      // previous account's customer/employee names don't linger on disk.
      for (final key in prefs.getKeys().where((k) => k.startsWith('dd_'))) {
        await prefs.remove(key);
      }
    } catch (_) {}
  }

  /// Clear cached client
  static void clearClientCache() {
    _client = null;
    _lastAuthTime = null;
  }

  /// Get last used server URL
  static Future<String?> getLastServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastServerUrl');
  }

  /// Get last used database
  static Future<String?> getLastDatabase() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('lastDatabase');
  }

  /// Set last server info
  static Future<void> setLastServerInfo({
    required String serverUrl,
    required String database,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastServerUrl', serverUrl);
    await prefs.setString('lastDatabase', database);
  }

  /// Persists and activates a session created elsewhere (two-factor login or a restored session
  /// cookie).
  ///
  /// Normalizes [serverUrl], stores the session together with [password] and makes [client] the
  /// active client.
  static Future<void> saveSessionFromExistingSession(
    OdooClient client,
    OdooSession session,
    String serverUrl,
    String password,
  ) async {
    // Unlike every other place a session gets created, this path (2FA /
    // stored-session-cookie restore) took `serverUrl` completely as
    // given -- no trim, no scheme check, no trailing-slash strip. That
    // meant the SAME server could end up saved under a differently
    // formatted string depending on which login path was used, which is
    // exactly what let one account be persisted as two different rows in
    // `storedAccounts` (see `SessionService.storeAccount`).
    serverUrl = normalizeServerUrl(serverUrl);

    final sessionData = AppSessionData(
      odooSession: session,
      password: password,

      //  no password
      serverUrl: serverUrl,
      database: session.dbName,
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
      selectedCompanyId: session.companyId,
      isStockUser: false,
      allowedCompanyIds: session.allowedCompanies.map((s) => s.id).toList(),

      // Must be carried over like loginAndSaveSession does. Leaving it
      // unset made every 2FA login store a null version, which
      // checkCurrentSessionAccess then parsed as major version 0 and used
      // to pick the pre-18 `has_group` call shape — a call that fails
      // outright on Odoo 18/19 and was being reported to the user as
      // "your account is a portal user".
      version: session.serverVersion,
    );

    await sessionData.saveToPrefs();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('lastServerUrl', serverUrl);
    await prefs.setString('lastDatabase', session.dbName);

    _client = client;
    _cachedSession = sessionData;
    _lastAuthTime = DateTime.now();

    ConnectivityService.instance.setCurrentServerUrl(serverUrl);
    _onSessionUpdated?.call(sessionData);
  }
}
