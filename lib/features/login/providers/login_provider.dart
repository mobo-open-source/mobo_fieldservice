import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../../core/utils/server_url_policy.dart';
import '../../../core/utils/server_url_utils.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/services/device_user_agent.dart';
import '../../../core/services/odoo_http_client.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/session_service.dart';
import '../../../core/services/database_expiry_service.dart';
import '../services/odoo_server_database.dart';
import '../services/odoo_totp_service.dart';

/// Outcome of [LoginProvider.resolveServerDatabase].
enum ServerDatabaseResolution {
  /// [LoginProvider.database] now holds the database the server picked, and
  /// the account is signed in on it for [LoginProvider.login] to take over.
  resolved,

  /// The account needs its two-factor code; the half-signed-in session is in
  /// [LoginProvider.pendingTwoFactorSessionId].
  twoFactorRequired,

  /// [LoginProvider.errorMessage] says why.
  failed,
}

/// Outcome of [LoginProvider.login], used by the UI to pick the feedback or next screen.
enum LoginResult {
  /// Signed in and the account may use the app.
  success,
  /// The account has two-factor authentication enabled; the TOTP step must follow.
  twoFactorRequired,
  /// The form is incomplete, or the server rejected the username / password or database.
  invalidCredentials,
  /// The server could not be reached (offline, refused, timed out).
  networkError,
  /// Credentials were valid but the user may not use the app (portal user or missing Field Service rights).
  accessDenied,
  /// The database is expired and cannot be used.
  databaseExpired,
}

/// View-model of the login flow (server setup, credentials and account storage).
///
/// Owns the form controllers, loads remembered servers and databases from local
/// storage, fetches the database list of a server, performs the password login and
/// exposes loading / error state to the screens. Errors are reported as readable
/// messages in [errorMessage] rather than thrown.
class LoginProvider with ChangeNotifier {
  /// Key of the form currently bound to this provider, used for validation.
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  /// True once the server answered with a non-empty database list, or a
  /// database was settled for one that hides it: the URL looks valid.
  bool urlCheck = false;
  /// Disables the input fields while a login request is running.
  bool disableFields = false;
  /// Name of the selected database, or null when none is selected.
  String? database;
  /// Latest user-facing error, or null when there is none.
  String? errorMessage;
  /// True while a login request is running.
  bool isLoading = false;
  /// True while the database list is being fetched from the server.
  bool isLoadingDatabases = false;
  /// Database names offered in the database dropdown.
  List<String> dropdownItems = [];
  /// The server hides its database list (`list_db = False`) but picks its own
  /// database (`db_name` / `dbfilter`): there is nothing to choose, and
  /// [resolveServerDatabase] learns the name at sign-in.
  bool serverPicksDatabase = false;
  /// The server hides its database list and the database is settled without
  /// the user: its own ([serverPicksDatabase]) or the one last signed into on
  /// it, in [database]. The server step shows no database field then.
  bool databaseSettled = false;
  /// Counts the calls to [fetchDatabaseList], and the edits that outdate one.
  /// The URL is checked while it is being typed, and a check of a half-typed
  /// one can fail long after the full URL was found: only the latest may
  /// report.
  int _databaseCheck = 0;
  /// The half-signed-in session [resolveServerDatabase] leaves for an account
  /// with two-factor authentication.
  String? pendingTwoFactorSessionId;
  /// The sign-in [resolveServerDatabase] made through Odoo's login form; the
  /// app's own sign-in takes it over rather than signing in a second time.
  ServerDatabaseSession? _serverDatabaseSession;
  /// Client created from a session established outside the password flow (the two-factor path).
  OdooClient? client;
  /// Whether the password field hides its text.
  bool obscurePassword = true;
  /// Known server URLs (full, with protocol), most relevant first.
  List<String> _previousUrls = [];
  /// Server URLs offered as autocomplete suggestions.
  List<String> get previousUrls => _previousUrls;
  final Map<String, String> _serverDatabaseMap =
  {}; /// Maps server URL to last used database
  /// Set in [dispose] so late async completions do not notify listeners.
  bool _disposed = false;
  /// Protocol (`http://` or `https://`) applied to URLs typed without one.
  String _selectedProtocol = 'https://';
  /// Protocol currently selected for the server URL.
  String get selectedProtocol => _selectedProtocol;
  /// Set once the saved servers and database mappings have been loaded.
  bool _isInitialized = false;
  /// Whether the saved servers and database mappings have finished loading.
  bool get isInitialized => _isInitialized;

  /// Controller of the server address field; holds the host without protocol.
  final TextEditingController urlController = TextEditingController();
  /// Controller of the email / login field.
  final TextEditingController emailController = TextEditingController();
  /// Controller of the password field.
  final TextEditingController passwordController = TextEditingController();

  /// Creates the provider and starts loading remembered servers and databases in the background.
  LoginProvider() {
    _loadSavedCredentials();
  }

  /// Try to find a saved database for the current URL, handling protocol differences
  String? _resolveSavedDatabaseForUrl(String fullUrl) {
    // Exact match first
    if (_serverDatabaseMap.containsKey(fullUrl)) {
      return _serverDatabaseMap[fullUrl];
    }

    // Try alternate protocol (http <-> https)
    String alt;
    if (fullUrl.startsWith('https://')) {
      alt = 'http://${fullUrl.substring(8)}';
    } else if (fullUrl.startsWith('http://')) {
      alt = 'https://${fullUrl.substring(7)}';
    } else {
      // If somehow no protocol, check both
      alt = 'https://$fullUrl';
      if (_serverDatabaseMap.containsKey(alt)) return _serverDatabaseMap[alt];
      alt = 'http://$fullUrl';
      if (_serverDatabaseMap.containsKey(alt)) return _serverDatabaseMap[alt];
      return null;
    }
    if (_serverDatabaseMap.containsKey(alt)) {
      return _serverDatabaseMap[alt];
    }

    // Normalize trailing slash differences
    String stripSlash(String u) => u.endsWith('/') ? u.substring(0, u.length - 1) : u;
    final noSlash = stripSlash(fullUrl);
    if (_serverDatabaseMap.containsKey(noSlash)) {
      return _serverDatabaseMap[noSlash];
    }
    final altNoSlash = stripSlash(alt);
    if (_serverDatabaseMap.containsKey(altNoSlash)) {
      return _serverDatabaseMap[altNoSlash];
    }
    return null;
  }

  /// Marks the provider as disposed and releases the text controllers.
  @override
  void dispose() {
    _disposed = true;
    urlController.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  /// Notifies listeners unless the provider was already disposed (safe for async callbacks).
  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Shows or hides the password text.
  void togglePasswordVisibility() {
    obscurePassword = !obscurePassword;
    notifyListeners();
  }

  /// Sets the protocol (`http://` or `https://`) used for the server URL.
  void setProtocol(String protocol) {
    _selectedProtocol = protocol;
    notifyListeners();
  }

  /// Persist a full server URL (including protocol) into history immediately
  Future<void> seedUrlToHistory(String fullUrl) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (fullUrl.isEmpty) return;
      List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
      // Normalize trailing slash
      String u = fullUrl.endsWith('/') ? fullUrl.substring(0, fullUrl.length - 1) : fullUrl;
      // Move to front if already exists
      urls.removeWhere((e) => e == u);
      urls.insert(0, u);
      if (urls.length > 10) {
        urls = urls.take(10).toList();
      }
      await prefs.setStringList('previous_server_urls', urls);
      _previousUrls = urls;
      _safeNotifyListeners();
    } catch (_) {}
  }

  /// Loads remembered servers and their databases from local storage.
  ///
  /// Builds [previousUrls] from the last used server, the current session, stored
  /// accounts and the saved history (de-duplicated, normalized). Reads server to
  /// database mappings from the consolidated JSON map, the legacy per-server keys and
  /// the last used pair. If the URL field is empty it is prefilled with the first
  /// server and its database list is fetched. Failures are swallowed; the provider
  /// is marked initialized either way.
  Future<void> _loadSavedCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1) Start with any explicitly saved history from previous logins
      final historyUrls = prefs.getStringList('previous_server_urls') ?? [];

      // We'll maintain insertion order and uniqueness
      final Set<String> orderedUnique = <String>{};

      // Helper to add if non-empty and normalized
      /// Trims [url], adds the selected protocol if it has none and removes a trailing slash.
      String _normalize(String url) {
        String u = url.trim();
        if (u.isEmpty) return u;
        // Ensure protocol prefix for consistency in display/saving
        if (!u.startsWith('http://') && !u.startsWith('https://')) {
          u = '$_selectedProtocol$u';
        }
        if (u.endsWith('/')) u = u.substring(0, u.length - 1);
        return u;
      }

      /// Adds the normalized [url] to the ordered, de-duplicated set of known servers.
      void addUrl(String? url) {
        if (url == null) return;
        final normalized = _normalize(url);
        if (normalized.isEmpty) return;
        orderedUnique.add(normalized);
      }

      // 2) Last used server info (persists across logout) - prefer to show first
      try {
        final lastFromPrefs = prefs.getString('lastServerUrl');
        // If missing in prefs directly, also try through manager API
        if (lastFromPrefs != null && lastFromPrefs.isNotEmpty) {
          addUrl(lastFromPrefs);
        } else {
          final lastViaMgr = await OdooSessionManager.getLastServerUrl();
          addUrl(lastViaMgr);
        }
      } catch (_) {}

      // 3) Add current session server (if any)
      try {
        final current = await OdooSessionManager.getCurrentSession();
        addUrl(current?.serverUrl);
      } catch (_) {}

      // 4) Add any stored account URLs from SessionService (initialized in AppEntry)
      try {
        final accounts = SessionService.instance.storedAccounts;
        for (final acc in accounts) {
          // Try multiple possible keys to be robust
          addUrl(acc['url']?.toString());
          addUrl(acc['serverUrl']?.toString());
        }
      } catch (_) {}

      // 5) Finally, append historyUrls (keeps their order, deduped by set)
      for (final u in historyUrls) {
        addUrl(u);
      }

      _previousUrls = orderedUnique.toList();

      // Load server-database mappings
      // 4.a) Preferred: consolidated JSON map
      try {
        final rawMap = prefs.getString('server_db_map');
        if (rawMap != null && rawMap.isNotEmpty) {
          final Map<String, dynamic> decoded = Map<String, dynamic>.from(
            jsonDecode(rawMap),
          );
          decoded.forEach((k, v) {
            if (v is String && v.isNotEmpty) {
              _serverDatabaseMap[k] = v;
            }
          });
        }
      } catch (_) {}

      // 4.b) Backward-compat: scan individual keys if any
      try {
        final mappingKeys = prefs.getKeys().where(
              (key) => key.startsWith('server_db_'),
        );
        for (final key in mappingKeys) {
          final serverUrl = key.substring(10); // Remove 'server_db_' prefix
          final dbName = prefs.getString(key);
          if (dbName != null) {
            _serverDatabaseMap[serverUrl] = dbName;
          }
        }
      } catch (_) {}

      // Also seed mapping from lastServerUrl/lastDatabase if present
      final lastServer = prefs.getString('lastServerUrl');
      final lastDb = prefs.getString('lastDatabase');
      if ((lastServer != null && lastServer.isNotEmpty) &&
          (lastDb != null && lastDb.isNotEmpty)) {
        _serverDatabaseMap[lastServer] = lastDb;
      }

      if (_previousUrls.isNotEmpty && urlController.text.isEmpty) {
        final fullUrl = _previousUrls.first;

        _selectedProtocol = extractProtocol(fullUrl);
        urlController.text = extractDomain(fullUrl);


        Future.microtask(() {
          if (isValidUrl(urlController.text)) {
            fetchDatabaseList();
          }
        });
      }

      _isInitialized = true;
      _safeNotifyListeners();
    } catch (e) {
      _isInitialized = true;
      _safeNotifyListeners();
    }
  }

  /// Remembers the current server URL and selected database after a successful login.
  ///
  /// Adds the URL to the history (max 10 entries, newest first) and stores the
  /// server to database mapping in both the legacy per-key format and the
  /// consolidated JSON map. Storage errors are ignored.
  Future<void> _saveCredentials() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final fullUrl = getFullUrl();

      // Save server URL to history
      List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
      if (fullUrl.isNotEmpty && !urls.contains(fullUrl)) {
        urls.insert(0, fullUrl);
        if (urls.length > 10) {
          urls = urls.take(10).toList();
        }
        await prefs.setStringList('previous_server_urls', urls);
        _previousUrls = urls;
      }

      // Save server-database mapping
      if (fullUrl.isNotEmpty && database != null && database!.isNotEmpty) {
        // Backward-compat per-key storage
        await prefs.setString('server_db_$fullUrl', database!);
        _serverDatabaseMap[fullUrl] = database!;

        // Consolidated JSON map for reliable retrieval
        try {
          final existing = prefs.getString('server_db_map');
          final Map<String, dynamic> map = existing != null && existing.isNotEmpty
              ? Map<String, dynamic>.from(jsonDecode(existing))
              : <String, dynamic>{};
          map[fullUrl] = database!;
          await prefs.setString('server_db_map', jsonEncode(map));
        } catch (_) {}
      }
    } catch (e) {
    }
  }

  /// Normalizes [url] using the selected protocol as default scheme.
  String _normalizeUrl(String url) =>
      normalizeServerUrl(url, defaultScheme: _selectedProtocol);

  /// Returns the URL field as a full URL including protocol, or an empty string when the field is empty.
  String getFullUrl() {
    final url = urlController.text.trim();
    if (url.isEmpty) return '';
    return normalizeServerUrl(url, defaultScheme: _selectedProtocol);
  }

  /// Returns the protocol prefix of [fullUrl], or the selected protocol when it has none.
  String extractProtocol(String fullUrl) {
    if (fullUrl.startsWith('https://')) return 'https://';
    if (fullUrl.startsWith('http://')) return 'http://';
    return _selectedProtocol;
  }

  /// Returns [fullUrl] without its `http://` or `https://` prefix.
  String extractDomain(String fullUrl) {
    if (fullUrl.startsWith('https://')) return fullUrl.substring(8);
    if (fullUrl.startsWith('http://')) return fullUrl.substring(7);
    return fullUrl;
  }

  /// Splits [fullUrl] into the protocol selector and the URL field text.
  ///
  /// Does not notify listeners.
  void setUrlFromFullUrl(String fullUrl) {
    final protocol = extractProtocol(fullUrl);
    final domain = extractDomain(fullUrl);
    _selectedProtocol = protocol;
    urlController.text = domain;

  }

  /// Resets all fields and state to their initial values.
  void clearForm() {
    _databaseCheck++;
    urlController.clear();
    emailController.clear();
    passwordController.clear();
    database = null;
    dropdownItems.clear();
    serverPicksDatabase = false;
    databaseSettled = false;
    urlCheck = false;
    errorMessage = null;
    isLoading = false;
    isLoadingDatabases = false;
    disableFields = false;
    notifyListeners();
  }

  /// Fetches the list of databases from the server in the URL field.
  ///
  /// Posts to Odoo's `/web/database/list` endpoint (certificate validation is relaxed
  /// for this probe). On success fills [dropdownItems], sets [urlCheck] and picks a
  /// database: the one saved for this server, else the previous selection, else the
  /// last used one, else the first. On failure clears the database state and sets a
  /// message in [errorMessage] describing the likely cause (TLS, DNS, timeout,
  /// disabled database listing, wrong protocol...).
  ///
  /// A hidden (`list_db = False`) or empty list settles on the database the
  /// server picks itself, else the one last signed into on it (see
  /// [databaseSettled]); with neither, a hidden list is reported in Odoo's
  /// own words.
  ///
  /// Only the latest lookup reports: one outdated by a newer one or by an edit
  /// of the address (see [clearSettledDatabase]) changes nothing.
  Future<void> fetchDatabaseList() async {
    final check = ++_databaseCheck;
    bool outdated() => _isOutdatedCheck(check);
    // A lookup outdated by this one no longer stops the spinner itself.
    isLoadingDatabases = false;

    if (urlController.text.trim().isEmpty) {
      _resetDatabaseState();
      errorMessage = 'Please enter a server URL first.';
      _safeNotifyListeners();
      return;
    }

    if (!isValidUrl(urlController.text.trim())) {
      _resetDatabaseState();
      errorMessage = 'Please enter a valid server URL.';
      _safeNotifyListeners();
      return;
    }

    // Plain HTTP only for servers on a local network or VPN: nothing,
    // not even the database list request, goes to a public HTTP address.
    final policyError =
        ServerUrlPolicy.violation(_normalizeUrl(urlController.text));
    if (policyError != null) {
      _resetDatabaseState();
      errorMessage = policyError;
      _safeNotifyListeners();
      return;
    }

    // Preserve the current selection while reloading
    final String? previousSelection = database;

    isLoadingDatabases = true;
    urlCheck = false;
    errorMessage = null;
    // Do not nullify the current database here; keep it until new list arrives
    dropdownItems.clear();
    serverPicksDatabase = false;
    databaseSettled = false;
    _safeNotifyListeners();

    try {
      final baseUrl = _normalizeUrl(urlController.text);



      final HttpClient httpClient = HttpClient()
        ..connectionTimeout = const Duration(seconds: 12)
        ..idleTimeout = const Duration(seconds: 10)
        // No `badCertificateCallback`: it accepted ANY certificate for this
        // request, so a forged one could feed in a fake database list. The
        // sign-in itself always verified certificates, so a server with an
        // invalid one could list databases but never log in anyway.
        ..maxConnectionsPerHost = 5;
      final request = await httpClient.postUrl(
        Uri.parse('$baseUrl/web/database/list'),
      );

      request.headers.set('Content-Type', 'application/json');
      request.headers.set(HttpHeaders.userAgentHeader, DeviceUserAgent.value);
      request.write(jsonEncode({'jsonrpc': '2.0', 'method': 'call', 'params': {}, 'id': 1}));

      final String responseBody;
      try {
        // A server can accept the connection and then never answer.
        final response = await request.close().timeout(
          const Duration(seconds: 15),
        );
        responseBody = await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 15));
      } finally {
        httpClient.close(force: true);
      }
      if (outdated()) return;

      // A hidden (`list_db = False`) or empty list: the server may still pick
      // its own database, or one was signed into on it before.
      if (!_listsDatabases(responseBody) &&
          (await _useServerPickedDatabase(baseUrl, check) ||
              await _useRememberedDatabase(baseUrl, check))) {
        return;
      }
      // An answer for an address that has since been edited.
      if (outdated()) return;

      final jsonResponse = jsonDecode(responseBody);

      // Odoo answers a hidden list with a JSON-RPC error (`AccessDenied`).
      final result = jsonResponse is Map ? jsonResponse['result'] : null;
      if (result is! List) {
        // Odoo's own words for a hidden list with no database it picks.
        errorMessage =
            'The database manager has been disabled by the administrator';
        _resetDatabaseState();
        return;
      }

      final resu = result.map((db) => db.toString()).toList();

      final dbList = resu as List<dynamic>;
      if (dbList.isEmpty) {
        errorMessage = 'No databases found on this server.';
        urlCheck = false;
      } else {
        final uniqueDbList = dbList.toSet().toList();
        uniqueDbList.sort((a, b) => a.toString().compareTo(b.toString()));
        dropdownItems = uniqueDbList.map((e) => e.toString()).toList();
        urlCheck = true;

        // Persist the validated URL to history immediately so suggestions work before the first login
        try {
          final prefs = await SharedPreferences.getInstance();
          if (outdated()) return;
          final fullUrl = getFullUrl();
          if (fullUrl.isNotEmpty) {
            List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
            if (!urls.contains(fullUrl)) {
              urls.insert(0, fullUrl);
              if (urls.length > 10) {
                urls = urls.take(10).toList();
              }
              await prefs.setStringList('previous_server_urls', urls);
              _previousUrls = urls;
            }
          }
        } catch (_) {}
        if (outdated()) return;

        // Smart database selection logic:
        // 1. Check if there's a saved database for this server URL
        final fullUrl = getFullUrl();
        final savedDatabase = _resolveSavedDatabaseForUrl(fullUrl);

        if (savedDatabase != null && dropdownItems.contains(savedDatabase)) {
          // Auto-select the previously used database for this server
          database = savedDatabase;
        } else if (previousSelection != null &&
            dropdownItems.contains(previousSelection)) {
          // Restore previous selection if still available
          database = previousSelection;
        } else {
          // 2. Fallback: check lastServerUrl/lastDatabase from prefs via manager
          try {
            final lastUrl = await OdooSessionManager.getLastServerUrl();
            final lastDb = await OdooSessionManager.getLastDatabase();
            if (outdated()) return;

            String normalize(String u) {
              String x = u.trim();
              if (x.endsWith('/')) x = x.substring(0, x.length - 1);
              return x;
            }

            bool urlsMatch(String? a, String? b) {
              if (a == null || b == null) return false;
              final A = normalize(a);
              final B = normalize(b);
              // Compare ignoring protocol
              String stripProto(String s) => s
                  .replaceFirst(RegExp('^https?://'), '');
              return stripProto(A) == stripProto(B);
            }

            if (lastUrl != null && lastDb != null &&
                dropdownItems.contains(lastDb) &&
                urlsMatch(lastUrl, fullUrl)) {
              database = lastDb;
            }
          } catch (_) {}

          // 3. As a final fallback, default to first database, also in place
          // of one kept from another server that this one does not have
          if (!dropdownItems.contains(database)) {
            database = uniqueDbList.first.toString();
          }
        }
      }
    } on HandshakeException catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('tls') || msg.contains('ssl') || msg.contains('handshake')) {
        errorMessage =
            'SSL/TLS handshake failed. The server may not support HTTPS. '
            'Try switching to HTTP instead of HTTPS.';
      } else {
        errorMessage =
            'Secure connection failed. The server certificate could not be '
            'verified; please contact your administrator.';
      }
      _resetDatabaseState();
    } on SocketException catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('network is unreachable') || msg.contains('no route to host')) {
        errorMessage =
            'No internet connection. Please check your network settings and try again.';
      } else if (msg.contains('connection refused')) {
        errorMessage =
            'Connection refused. Please verify the server URL and port are correct, '
            'and that the server is running.';
      } else if (msg.contains('connection timed out') || msg.contains('timed out')) {
        errorMessage =
            'Connection timed out. The server may be slow or unreachable. Please try again.';
      } else if (msg.contains('host lookup failed') || msg.contains('failed host lookup')) {
        errorMessage =
            'Server not found. Please check the server URL for typos and verify your DNS settings.';
      } else if (msg.contains('ssl') || msg.contains('certificate') || msg.contains('tls')) {
        errorMessage =
            'SSL certificate error. Please contact your administrator '
            'about the server certificate.';
      } else {
        errorMessage =
            'Network error: ${e.message}. Please check your internet connection and server URL.';
      }
      _resetDatabaseState();
    } on TimeoutException catch (_) {
      if (outdated()) return;
      errorMessage =
          'Connection timed out. The server may be slow or unreachable. '
          'Try switching between HTTP and HTTPS, then try again.';
      _resetDatabaseState();
    } on TlsException catch (e) {
      if (outdated()) return;
      errorMessage =
          'TLS/SSL error. The server certificate may be invalid or the server '
          'does not support HTTPS. Please contact your administrator.';
      _resetDatabaseState();
    } on OdooException catch (e) {
      if (outdated()) return;
      errorMessage = _formatOdooError(e);
      _resetDatabaseState();
    } on FormatException catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('html') || msg.contains('<!doctype') || msg.contains('<html')) {
        errorMessage =
            'Invalid server response. This may not be an Odoo server, '
            'Check if HTTPS should be HTTP.';
      } else {
        errorMessage =
            'Server returned an unexpected data format. '
            'Please verify this is a valid Odoo server URL.';
      }
      _resetDatabaseState();
    } on HttpException catch (e) {
      if (outdated()) return;
      final msg = e.message.toLowerCase();
      if (msg.contains('301') || msg.contains('302') || msg.contains('redirect')) {
        errorMessage =
            'Server redirected the request. Try switching between HTTP and HTTPS.';
      } else {
        errorMessage =
            'HTTP error: ${e.message}. Please verify the server URL is correct.';
      }
      _resetDatabaseState();
    } catch (e) {
      if (outdated()) return;
      final msg = e.toString().toLowerCase();
      if (msg.contains('ssl') || msg.contains('certificate') || msg.contains('tls') || msg.contains('handshake')) {
        errorMessage =
            'SSL/Certificate error. Try switching from HTTPS to HTTP '
            'or contact your administrator.';
      } else if (msg.contains('http') && msg.contains('https')) {
        errorMessage =
            'Protocol mismatch. Try switching between HTTP and HTTPS.';
      } else if (msg.contains('refused') || msg.contains('unreachable')) {
        errorMessage =
            'Cannot reach the server. Please check the URL and your internet connection.';
      } else {
        errorMessage =
            'Unexpected error: ${e.toString()}. '
            'Please verify your server URL and try again.';
      }
      _resetDatabaseState();
    } finally {
      if (!outdated()) {
        isLoadingDatabases = false;
        _safeNotifyListeners();
      }
    }
  }

  /// Clears the selected database, the dropdown items, the URL-valid flag
  /// and any settled database.
  void _resetDatabaseState() {
    database = null;
    urlCheck = false;
    dropdownItems.clear();
    serverPicksDatabase = false;
    databaseSettled = false;
  }

  /// Drops what was found for the server URL as it was, or went wrong with it,
  /// once the URL is edited, and any check of that URL still under way: Next
  /// stays off until the check for the new one finds it.
  void clearSettledDatabase() {
    _databaseCheck++;
    isLoadingDatabases = false;
    urlCheck = false;
    errorMessage = null;
    if (databaseSettled) _resetDatabaseState();
    _safeNotifyListeners();
  }

  /// Whether the lookup numbered [check] is out of date: the URL has been
  /// edited or looked up again since, or the provider is gone.
  bool _isOutdatedCheck(int check) => _disposed || check != _databaseCheck;

  /// Whether a `/web/database/list` reply names at least one database.
  static bool _listsDatabases(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody);
      final result = decoded is Map ? decoded['result'] : null;
      return result is List && result.isNotEmpty;
    } on FormatException {
      return false;
    }
  }

  /// Switches to [serverPicksDatabase] when the server, whose list is hidden
  /// or empty, picks its own database. Returns whether it does; a changed
  /// address is left to the lookup for the new one.
  Future<bool> _useServerPickedDatabase(String baseUrl, int check) async {
    // Checked over the same strict TLS the sign-in itself uses, so this mode
    // is only offered where that sign-in can go through.
    final odooHttp = OdooHttpClient();
    final bool picks;
    try {
      picks = await OdooServerDatabase.serverPicksDatabase(
        baseUrl,
        client: odooHttp,
      );
    } finally {
      odooHttp.close();
    }
    if (_isOutdatedCheck(check)) return true;
    if (!picks) return false;
    _resetDatabaseState();
    serverPicksDatabase = true;
    databaseSettled = true;
    urlCheck = true;
    errorMessage = null;
    return true;
  }

  /// Settles on the database last signed into on [baseUrl]'s server, for a
  /// server that hides its list and picks no database itself. Returns whether
  /// there is one; a changed address is left to the lookup for the new one.
  Future<bool> _useRememberedDatabase(String baseUrl, int check) async {
    final remembered = await OdooServerDatabase.rememberedDatabase(baseUrl);
    if (_isOutdatedCheck(check)) return true;
    if (remembered == null) return false;
    _resetDatabaseState();
    database = remembered;
    databaseSettled = true;
    urlCheck = true;
    errorMessage = null;
    return true;
  }

  /// Signs in on the database a [serverPicksDatabase] server picks, through
  /// Odoo's login form, and stores its name in [database]. [login] (or adding
  /// the account) then takes that session over with
  /// [takeServerDatabaseSession] instead of signing in again.
  Future<ServerDatabaseResolution> resolveServerDatabase() async {
    isLoading = true;
    disableFields = true;
    errorMessage = null;
    pendingTwoFactorSessionId = null;
    _serverDatabaseSession = null;
    _safeNotifyListeners();

    try {
      final serverUrl = _normalizeUrl(urlController.text);
      // Never send a password to a public server over plain HTTP.
      ServerUrlPolicy.ensureAllowed(serverUrl);
      final odooHttp = OdooHttpClient();
      try {
        final signedIn = await OdooServerDatabase.signInOnServerDatabase(
          serverUrl: serverUrl,
          login: emailController.text.trim(),
          password: passwordController.text.trim(),
          client: odooHttp,
        );
        database = signedIn.database;
        _serverDatabaseSession = signedIn;
      } finally {
        odooHttp.close();
      }
      return ServerDatabaseResolution.resolved;
    } on ServerDatabaseTwoFactorRequired catch (e) {
      pendingTwoFactorSessionId = e.sessionId;
      return ServerDatabaseResolution.twoFactorRequired;
    } on ServerDatabaseSignInException catch (e) {
      errorMessage = e.message;
    } on InsecureServerException catch (e) {
      errorMessage = e.message;
    } on SocketException catch (e) {
      if (e.toString().contains('Network is unreachable')) {
        errorMessage =
            'No internet connection. Please check your network settings.';
      } else if (e.toString().contains('Connection refused')) {
        errorMessage =
            'Server is not responding. Please verify the server URL is '
            'correct.';
      } else {
        errorMessage =
            'Network error occurred. Please check your internet connection '
            'and server URL.';
      }
    } on TimeoutException catch (_) {
      errorMessage =
          'Connection timed out. The server may be slow or unreachable. '
          'Please try again.';
    } catch (_) {
      errorMessage =
          'Login failed. Please check your credentials and server settings.';
    } finally {
      isLoading = false;
      disableFields = false;
      _safeNotifyListeners();
    }
    return ServerDatabaseResolution.failed;
  }

  /// The session [resolveServerDatabase] signed in on [database], read back
  /// from Odoo as a sign-in by name returns it, or null when there is none.
  /// It is handed out once.
  Future<OdooSession?> takeServerDatabaseSession() async {
    final signedIn = _serverDatabaseSession;
    _serverDatabaseSession = null;
    if (signedIn == null || signedIn.database != database) return null;
    final totpService = OdooTotpService();
    try {
      final info = await totpService.fetchSessionInfo(
        serverUrl: _normalizeUrl(urlController.text),
        sessionId: signedIn.sessionId,
      );
      return OdooSession.fromSessionInfo(
        info,
      ).updateSessionId(signedIn.sessionId);
    } finally {
      totpService.dispose();
    }
  }

  /// Maps an [OdooException] to a readable message based on keywords in its text (404, 403, 500, timeout, SSL, refused).
  String _formatOdooError(OdooException e) {
    final message = e.message.toLowerCase();
    if (message.contains('404') || message.contains('not found')) {
      return 'Server not found. Please verify your server URL is correct and the server is running.';
    } else if (message.contains('403') || message.contains('forbidden')) {
      return 'Access denied. The server may not allow database listing or requires authentication.';
    } else if (message.contains('500') ||
        message.contains('internal server error')) {
      return 'Server error occurred. Please contact your system administrator or try again later.';
    } else if (message.contains('timeout') || message.contains('timed out')) {
      return 'Connection timed out. Please check your internet connection and try again.';
    } else if (message.contains('ssl') || message.contains('certificate')) {
      return 'SSL certificate error. Please contact your administrator about the server certificate.';
    } else if (message.contains('connection refused') ||
        message.contains('refused')) {
      return 'Connection refused. Please verify the server URL and port number are correct.';
    } else {
      return 'Unable to connect to server. Please check your server URL and internet connection.';
    }
  }

  /// Sets the selected database and notifies listeners.
  void setDatabase(String? value) {
    database = value;
    notifyListeners();
  }

  /// Signs in with the entered credentials on the selected server and database.
  ///
  /// Validates the form, authenticates through [OdooSessionManager] (or takes
  /// over the session [resolveServerDatabase] signed in), then checks the
  /// account's access rights and stores it for account switching in parallel. A user
  /// without access is logged out again. On success the server and database are
  /// remembered. Failures set [errorMessage] and are mapped to a [LoginResult].
  Future<LoginResult> login(BuildContext context) async {
    if (!(formKey.currentState?.validate() ?? false)) {
      return LoginResult.invalidCredentials;
    }
    if (database == null || database!.isEmpty) {
      errorMessage = 'Please select a database first.';
      _safeNotifyListeners();
      return LoginResult.invalidCredentials;
    }

    isLoading = true;
    errorMessage = null;
    disableFields = true;
    _safeNotifyListeners();

    try {
      final serverUrl = _normalizeUrl(urlController.text);
      final userLogin = emailController.text.trim();
      final password = passwordController.text.trim();

      if (serverUrl.isEmpty || userLogin.isEmpty || password.isEmpty) {
        throw Exception('Please fill in all required fields.');
      }

      // On a server that picks its own database the account is already
      // signed in, by resolveServerDatabase: that session is the sign-in.
      final signedIn = await takeServerDatabaseSession();
      final loginSuccess = await OdooSessionManager.loginAndSaveSession(
        serverUrl: serverUrl,
        database: database!,
        userLogin: userLogin,
        password: password,
        otp: signedIn != null,
        odooClient: signedIn == null
            ? null
            : OdooClient(
                serverUrl,
                sessionId: signedIn,
                httpClient: OdooHttpClient(JsonCookiesClient()),
              ),
      );



      if (loginSuccess == LoginStatus.success) {
        final currentSession = await OdooSessionManager.getCurrentSession();

        // Checking portal/Field Service access and caching the account's
        // profile (so it shows up in Switch Accounts — see the note
        // below) are independent of each other's results, so they're
        // fired together instead of one after another. If access turns
        // out denied, the account just got stored only to be logged out
        // again right below — harmless, and rare next to the time this
        // saves in the common (access granted) case.
        final results = await Future.wait<Object?>([
          _checkAccessPermissions(),

          // Store account in SessionService for account switching. This
          // used to be an empty `if` block -- the comment said "store
          // account" but nothing inside it actually called
          // `storeAccount()`, so no login through this method (every
          // normal sign-in, and the re-auth-needed "switch account" path
          // in credentials_screen.dart) ever persisted a distinct entry
          // into `storedAccounts`. Whichever account this app happened
          // to store first (via `AppEntry`'s own separate, best-effort
          // side effect) was the only one that ever showed up correctly
          // in the Switch Accounts list; every other login just kept
          // re-authenticating without ever being recorded as its own
          // account.
          if (currentSession != null)
            SessionService.instance
                .storeAccount(
                  currentSession,
                  currentSession.password,
                  markAsCurrent: true,
                )
                .catchError((_) {})
          else
            Future<void>.value(),
        ]);
        final accessError = results[0] as String?;

        if (accessError != null) {
          await OdooSessionManager.logout();
          errorMessage = accessError;
          return LoginResult.accessDenied;
        }

        await _saveCredentials();
        await _setAuthenticationTimestamp();

        return  LoginResult.success;
      } else {
        if (loginSuccess == LoginStatus.twoFactorEnabled) {
          return LoginResult.twoFactorRequired;
        }

        if (loginSuccess == LoginStatus.databaseExpired) {
          errorMessage = DatabaseExpiredException.message;
          return LoginResult.databaseExpired;
        }

        errorMessage = 'Login failed. Please check your credentials.';
        return  LoginResult.invalidCredentials;
      }
    } on SocketException catch (e) {
      if (e.toString().contains('Network is unreachable')) {
        errorMessage =
        'No internet connection. Please check your network settings.';
      } else if (e.toString().contains('Connection refused')) {
        errorMessage =
        'Server is not responding. Please verify the server URL is correct.';
      } else {
        errorMessage =
        'Network error occurred. Please check your internet connection and server URL.';
      }
      return  LoginResult.networkError;
    } on TimeoutException catch (e) {
      errorMessage =
      'Connection timed out. The server may be slow or unreachable. Please try again.';
      return  LoginResult.networkError;
    } on InsecureServerException catch (e) {
      errorMessage = e.message;
      return LoginResult.networkError;
    } on OdooException catch (e) {
      final message = e.message.toLowerCase();
      if (DatabaseExpiryService.looksLikeExpiryError(message)) {
        errorMessage = DatabaseExpiredException.message;
        return LoginResult.databaseExpired;
      } else if (message.contains('invalid login') ||
          message.contains('access denied')) {
        errorMessage =
        'Incorrect email or password. Please check your login credentials.';
      } else if (message.contains('database')) {
        errorMessage =
        'Database access failed. Please verify the selected database is correct.';
      } else {
        errorMessage = _formatOdooError(e);
      }
      return  LoginResult.invalidCredentials;
    } catch (e) {
      if (DatabaseExpiryService.looksLikeExpiryError(e.toString())) {
        errorMessage = DatabaseExpiredException.message;
        return LoginResult.databaseExpired;
      }
      errorMessage =
      'Login failed. Please check your credentials and server settings.';
      return  LoginResult.invalidCredentials;
    } finally {
      isLoading = false;
      disableFields = false;
      _safeNotifyListeners();
    }
  }

  /// Returns an error message string if access should be denied, or null if allowed.
  ///
  /// Checks two things using res.users → has_group (version-aware):
  /// 1. Internal user: base.group_user  — blocks portal/public users
  /// 2. Field Service: industry_fsm.group_fsm_user or group_fsm_manager
  ///
  /// Odoo 18+: has_group(userId, 'xml_id')
  /// Odoo <18: has_group('xml_id')
  /// Delegates to [OdooSessionManager.checkCurrentSessionAccess] — the one
  /// place this portal/module/group check is implemented, so every path
  /// that can land the app in an authenticated state (password login here,
  /// 2FA via `onLoginSuccessFromSession` below, account switch, and the
  /// cold-start check in `AppEntry`) enforces exactly the same rule instead
  /// of each keeping its own copy to drift out of sync.
  Future<String?> _checkAccessPermissions() =>
      OdooSessionManager.checkCurrentSessionAccess();

  /// Stores the time of the last successful authentication in local storage.
  Future<void> _setAuthenticationTimestamp() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentTime = DateTime.now().millisecondsSinceEpoch;
      await prefs.setInt('lastSuccessfulAuth', currentTime);
    } catch (_) {}
  }

  /// Returns whether [url] parses to a URI with a scheme and host, adding the selected protocol if it has none.
  bool isValidUrl(String url) {
    try {
      String urlToValidate = url.trim();
      if (!urlToValidate.startsWith('http://') &&
          !urlToValidate.startsWith('https://')) {
        urlToValidate = '$_selectedProtocol$urlToValidate';
      }
      final uri = Uri.parse(urlToValidate);
      return uri.hasScheme && uri.host.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// Whether all fields are filled, a database is selected and nothing is loading.
  bool get isFormReady {
    return urlController.text.trim().isNotEmpty &&
        emailController.text.trim().isNotEmpty &&
        passwordController.text.trim().isNotEmpty &&
        (serverPicksDatabase || (database != null && database!.isNotEmpty)) &&
        !isLoading &&
        !isLoadingDatabases;
  }


  /// Returns null when the session is fully usable, or a user-facing
  /// denial message if the account turns out to be a portal user (or is
  /// otherwise missing the required modules/groups) — mirroring [login]'s
  /// own access-denied contract so the 2FA path enforces the identical
  /// rule instead of skipping it. The TOTP webview hands back a session
  /// cookie directly with no discrete "login succeeded" callback of its
  /// own, so unlike password login this was the one entry point that
  /// reached the app fully unchecked.
  Future<String?> onLoginSuccessFromSession(
      Map<String, dynamic> sessionInfo,
      { required String login,
        required String password2,
        required String serverUrls,
        required String databses,
        required String sessionId
      }


      ) async {
    try {
      // session_info's shape has been stable across Odoo 17/18/19 for these
      // keys, but cast defensively rather than crashing the whole login on
      // any future/unexpected server-side variation.
      final Map<String, dynamic> userCompanies =
          (sessionInfo['user_companies'] as Map<String, dynamic>?) ?? {};

      final List<Company> allowedCompanies =
      ((userCompanies['allowed_companies'] as Map<String, dynamic>?) ?? {})
          .values
          .map<Company>((e) => Company(
        id: e['id'] as int,
        name: e['name'] as String,
      ))
          .toList();

      final userContext =
          (sessionInfo['user_context'] as Map<String, dynamic>?) ?? {};

      final odooSession = OdooSession(
        id:sessionId ,
        userId: sessionInfo['uid'],
        partnerId: sessionInfo['partner_id'],
        userLogin: sessionInfo['username'],
        dbName: sessionInfo['db'],
        companyId: userCompanies['current_company'],
        userLang: userContext['lang'],
        userTz: userContext['tz'],
        isSystem: sessionInfo['is_system'] ?? false,
        allowedCompanies:allowedCompanies,
        userName: sessionInfo['username'],
        serverVersion: sessionInfo['server_version'],
      );


      // Persist last used server + database
      final prefs = await SharedPreferences.getInstance();
      // session_info has no 'server_url' key in stock Odoo — this must come
      // from the URL the caller actually authenticated against, not the
      // session payload, or every 2FA login silently wipes the saved value.
      await prefs.setString('lastServerUrl', serverUrls);
      await prefs.setString(
        'lastDatabase',
        sessionInfo['db'] ?? '',
      );

      // Mark logged in
      await prefs.setBool('isLoggedIn', true);

      final clientnew = OdooClient(
        serverUrls,
        sessionId: odooSession,
        httpClient: OdooHttpClient(JsonCookiesClient()),
      );





      client = clientnew;

      await OdooSessionManager.saveSessionFromExistingSession(
        client!,
        client!.sessionId!,
        serverUrls,
        password2,
      );

      final accessError = await _checkAccessPermissions();
      if (accessError != null) {
        await OdooSessionManager.logout();
        return accessError;
      }

      notifyListeners();
      return null;
    } catch (e) {
      rethrow;
    }
  }


}