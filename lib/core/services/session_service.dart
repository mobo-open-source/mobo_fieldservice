import 'package:mobo_feild_service/core/utils/odoo_binary_normalizer.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/appsession.dart';
import '../utils/server_url_utils.dart';
import 'odoo_http_client.dart';
import 'odoo_session_manager.dart';
import 'secure_storage_service.dart';

/// App-wide holder of the active Odoo session and the locally stored accounts used by the account switcher.
///
/// Notifies listeners whenever the session or account list changes. Passwords are
/// kept in secure storage, never in the stored account records.
class SessionService extends ChangeNotifier {
  /// Shared singleton instance.
  static final SessionService instance = SessionService._internal();
  /// Returns the shared [instance].
  factory SessionService() => instance;
  SessionService._internal();

  /// Session of the account currently in use, or null when signed out.
  AppSessionData? _currentSession;
  /// Whether [initialize] has completed.
  bool _isInitialized = false;
  /// Saved accounts, as maps persisted in shared preferences (most recently added first).
  List<Map<String, dynamic>> _storedAccounts = [];

  /// The session of the active account, or null when signed out.
  AppSessionData? get currentSession => _currentSession;
  /// Whether [initialize] has already run.
  bool get isInitialized => _isInitialized;
  /// Whether there is an active session.
  bool get hasValidSession => _currentSession != null;
  /// The saved accounts shown in the account switcher.
  List<Map<String, dynamic>> get storedAccounts => _storedAccounts;

  /// Loads the persisted session and accounts once and wires up the session callbacks.
  ///
  /// Also migrates legacy plain-text passwords to secure storage and makes sure the
  /// current account is present in the stored list. Safe to call repeatedly.
  Future<void> initialize() async {
    if (_isInitialized) {
      return;
    }

    // Set up session callbacks
    OdooSessionManager.setSessionCallbacks(
      onSessionUpdated: (sessionModel) {
        updateSession(sessionModel);
      },
      onSessionCleared: () {
        clearSession();
      },
      onSessionIdRotated: _replaceSessionId,
    );

    // Load current session
    _currentSession = await OdooSessionManager.getCurrentSession();

    // Load stored accounts
    await _loadStoredAccounts();

    // Migrate passwords from SharedPreferences to secure storage, then onto
    // the server-scoped keys
    await _migratePasswordsToSecureStorage();
    await _migrateLegacyPasswordKeys();

    // Auto-store current session if not already stored
    if (_currentSession != null) {
      await _autoStoreCurrentSession();
    }

    _isInitialized = true;
    notifyListeners();
  }

  /// Replaces the active session with [newSession] and notifies listeners.
  ///
  /// The stored account it belongs to takes its session id, which changes
  /// when Odoo rotates it, so a later switch back and logout use a live id.
  void updateSession(AppSessionData newSession) {
    _currentSession = newSession;
    final sessionId = newSession.sessionId;
    if (sessionId.isNotEmpty) {
      for (final account in _storedAccounts) {
        if (_isAccountOf(account, newSession)) account['sessionId'] = sessionId;
      }
    }
    notifyListeners();
  }

  /// Gives the stored account that had [previousId] the id Odoo replaced it
  /// with, also when it is not the active one.
  Future<void> _replaceSessionId(String previousId, String id) async {
    for (final account in _storedAccounts.toList()) {
      if (account['sessionId'] != previousId) continue;
      account['sessionId'] = id;
      await SecureStorageService.instance.writeAccountSessionId(account, id);
    }
  }

  /// Whether the stored [account] is [session]'s user on its server and
  /// database.
  static bool _isAccountOf(
    Map<String, dynamic> account,
    AppSessionData session,
  ) =>
      account['userId']?.toString() == session.userId.toString() &&
      normalizeServerUrl(account['serverUrl']?.toString() ?? '') ==
          normalizeServerUrl(session.serverUrl) &&
      account['database'] == session.database;

  /// Drops the in-memory active session and notifies listeners.
  void clearSession() {
    _currentSession = null;
    notifyListeners();
  }

  /// Signs out: clears the active session, then removes all stored accounts
  /// and every saved password and session id.
  ///
  /// Each step runs even if an earlier one fails, so no credential is left
  /// behind because, say, the active session couldn't be read.
  ///
  /// Every session the device forgets is ended on the server too, the active
  /// one under the id Odoo last rotated it to: otherwise it stays live in
  /// Odoo's Devices list with nothing left on the device to use or end it.
  Future<void> logout() async {
    final ending = <(String, String)>[];
    try {
      final active = await OdooSessionManager.getCurrentSession();
      final activeId = await OdooSessionManager.liveSessionId();
      if (active != null) ending.add((active.serverUrl, activeId));
      for (final account in _storedAccounts) {
        if (active != null && _isAccountOf(account, active)) continue;
        ending.add((
          (account['serverUrl'] ?? account['url'])?.toString() ?? '',
          account['sessionId']?.toString() ?? '',
        ));
      }
    } catch (_) {
      // Nothing to end on the server; the local sign-out still runs.
    }

    try {
      await OdooSessionManager.logout();
    } catch (_) {}

    // Clear stored accounts for privacy
    await _clearStoredAccountsData();

    // Passwords and session ids of every account (settings are kept)
    await _clearPasswordCaches();

    clearSession();

    // Fired and not awaited: a slow or unreachable server must not hold up
    // the sign-out itself.
    for (final (serverUrl, sessionId) in ending) {
      unawaited(
        OdooSessionManager.endServerSession(
          serverUrl: serverUrl,
          sessionId: sessionId,
        ),
      );
    }
  }

  // Account management methods

  /// Reads the saved accounts from shared preferences, skipping unreadable entries and merging duplicates.
  Future<void> _loadStoredAccounts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      List<String> storedAccountsJson =
          prefs.getStringList('stored_accounts') ?? [];

      _storedAccounts = storedAccountsJson
          .map((json) {
            try {
              final decoded = Map<String, dynamic>.from(jsonDecode(json));
              return decoded;
            } catch (e) {
              return null;
            }
          })
          .where((account) => account != null)
          .cast<Map<String, dynamic>>()
          .toList();

      // Put each account's session id back from secure storage. An id still
      // inside the JSON comes from an older version: it is kept in memory and
      // the save below moves it to secure storage.
      var hasLegacySessionIds = false;
      for (final account in _storedAccounts) {
        final legacy = account['sessionId']?.toString() ?? '';
        if (legacy.isNotEmpty) {
          hasLegacySessionIds = true;
          continue;
        }
        try {
          final saved = await SecureStorageService.instance
              .readAccountSessionId(account);
          if (saved != null && saved.isNotEmpty) account['sessionId'] = saved;
        } catch (_) {
          // Unreadable: the account still switches, by password instead.
        }
      }
      if (hasLegacySessionIds) await _saveStoredAccountsWithRetry();

      // Clean up any duplicate accounts
      await _cleanupDuplicateAccounts();

      notifyListeners();
    } catch (e) {
      _storedAccounts = [];
    }
  }

  /// Saves the current session as a stored account (with no password) if it is not already in the list.
  Future<void> _autoStoreCurrentSession() async {
    if (_currentSession == null) return;

    // Check if current session is already stored
    final currentExists = _storedAccounts.any(
      (account) =>
          account['userId'] == _currentSession!.userId.toString() &&
          account['serverUrl'] == _currentSession!.serverUrl &&
          account['database'] == _currentSession!.database,
    );

    if (!currentExists) {
      // A server that never answers must not hold up the start of the app. The
      // account is still stored if the answer comes later.
      await storeAccount(
        _currentSession!,
        '',
      ).timeout(const Duration(seconds: 15), onTimeout: () {});
    }
  }

  /// Merges stored accounts that refer to the same user, server and database.
  ///
  /// Server URLs are normalized before comparing. When duplicates differ, the one
  /// with a saved password wins. Persists the list only if something was removed.
  Future<void> _cleanupDuplicateAccounts() async {
    final uniqueAccounts = <String, Map<String, dynamic>>{};

    for (final account in _storedAccounts) {
      final userId = account['userId']?.toString() ?? '';

      // Normalized here (not just trusted as-stored) so any account
      // persisted before this normalization existed -- or by a path that
      // still somehow slipped through un-normalized -- still merges
      // correctly with its other rows instead of permanently being
      // treated as a distinct account.
      final serverUrl = normalizeServerUrl(
        account['serverUrl']?.toString() ?? '',
      );
      final database = account['database']?.toString() ?? '';

      if (userId.isEmpty || serverUrl.isEmpty || database.isEmpty) {
        continue;
      }

      final key = '${userId}_${serverUrl}_$database';

      if (!uniqueAccounts.containsKey(key)) {
        uniqueAccounts[key] = account;
      } else {
        final existing = uniqueAccounts[key]!;
        final currentHasPassword =
            account['password']?.toString().isNotEmpty == true;
        final existingHasPassword =
            existing['password']?.toString().isNotEmpty == true;

        if (currentHasPassword && !existingHasPassword) {
          uniqueAccounts[key] = account;
        }
      }
    }

    final originalCount = _storedAccounts.length;
    _storedAccounts = uniqueAccounts.values.toList();

    if (_storedAccounts.length != originalCount) {
      await _saveStoredAccountsWithRetry();
    }
  }

  /// Adds or updates the stored account for [session], keeping [password] in secure storage.
  ///
  /// Fetches the user's display name and photo with a client dedicated to this
  /// session so another signed-in account is never read by mistake. When
  /// [markAsCurrent] is true the other accounts are flagged as not current.
  /// Rethrows unexpected errors.
  Future<void> storeAccount(
    AppSessionData session,
    String password, {
    bool markAsCurrent = true,
  }) async {
    try {
      String? imageBase64;
      String userDisplayName = session.userLogin;

      // Try to fetch user details including image
      try {
        // A completely isolated client scoped to THIS session -- never
        // `OdooSessionManager.getClient()`'s shared/global client, which
        // can be authenticated as a *different* account right after an
        // "Add Account"/"Switch Account" flow (its `_client` isn't
        // necessarily updated in lockstep with
        // `_cachedSession`). Using the shared client here risked reading
        // this call's `[session.userId]` under the wrong identity and
        // caching the WRONG account's photo into `imageBase64` below —
        // permanently, since it's what every future switch-account list
        // render reads first. Mirrors the pattern already used by
        // `OdooSessionManager.checkUserAccess`.
        final client = OdooClient(
          session.serverUrl,
          sessionId: session.odooSession,
          httpClient: OdooHttpClient(
            null,
            OdooSessionManager.skipSessionRotationHeader,
          ),
        );

        final userDetails = OdooBinaryNormalizer.normalize(
          await client.callKw({
            'model': 'res.users',
            'method': 'read',
            'args': [
              [session.userId],
              ['name', 'image_1920'],
            ],
            'kwargs': {},

            // Add missing 'kwargs': {} here
          }),
        );

        if (userDetails is List && userDetails.isNotEmpty) {
          final user = userDetails.first as Map;
          final n = user['name'];
          if (n != null && n != false) {
            userDisplayName = n.toString();
          }
          final img = user['image_1920'];
          if (img != null && img != false) {
            imageBase64 = img.toString();
          }
        }
      } catch (e) {}

      // Both `url` and `serverUrl` are set from the SAME normalized string
      // so this record can never disagree with itself, and so it lines
      // up byte-for-byte with `_cleanupDuplicateAccounts()`'s dedup key
      // and `_isCurrentAccount()`'s live comparison in
      // `switch_account_widget.dart` -- see `normalizeServerUrl`'s own
      // doc comment for why that alignment matters (the same account,
      // added or logged into via different screens, could otherwise be
      // stored as two different-looking rows).
      final normalizedUrl = normalizeServerUrl(session.serverUrl);

      // Create account data (WITHOUT password - stored securely)
      final accountData = {
        'id': session.userId.toString(),
        'name': userDisplayName,
        'email': session.userLogin,
        'url': normalizedUrl,
        'database': session.database,
        'username': session.userLogin,
        'isCurrent': markAsCurrent,
        'lastLogin': DateTime.now().toIso8601String(),
        'imageBase64': imageBase64?.isNotEmpty == true ? imageBase64 : null,

        // Keep compatibility fields
        'userId': session.userId.toString(),
        'userName': userDisplayName,
        'serverUrl': normalizedUrl,

        // DON'T store password here - use secure storage
        // Odoo may have replaced the id while the details were fetched.
        'sessionId': OdooSessionManager.latestSessionId(session.sessionId),
      };

      // Mark all other accounts as not current only if this account is being marked as current
      if (markAsCurrent) {
        for (var account in _storedAccounts) {
          account['isCurrent'] = false;
        }
      }

      // Check if account already exists -- same fields (userId + server +
      // database) and same normalization as `_cleanupDuplicateAccounts`'s
      // key, so the two can never disagree about what counts as "the
      // same account".
      final existingIndex = _storedAccounts.indexWhere(
        (account) =>
            account['userId']?.toString() == accountData['userId'] &&
            normalizeServerUrl(account['serverUrl']?.toString() ?? '') ==
                normalizedUrl &&
            account['database'] == accountData['database'],
      );

      if (existingIndex != -1) {
        _storedAccounts[existingIndex] = accountData;
      } else {
        _storedAccounts.insert(0, accountData);
      }

      // Catches any duplicate this call just created or exposed (e.g. a
      // pre-existing un-normalized row that the upsert above didn't
      // match) immediately, rather than leaving it until the next full
      // app restart -- `_cleanupDuplicateAccounts()` previously only ran
      // once, in `initialize()`.
      await _cleanupDuplicateAccounts();
      await _saveStoredAccountsWithRetry();

      // Store password with multiple patterns
      if (password.isNotEmpty) {
        await _storePasswordWithMultiplePatterns(session, password);
      }

      notifyListeners();
    } catch (e) {
      rethrow;
    }
  }

  /// Saves [password] in secure storage under the account's server-, database-
  /// and user-scoped key ([SecureStorageService.passwordKey]).
  Future<void> _storePasswordWithMultiplePatterns(
    AppSessionData session,
    String password,
  ) async {
    if (password.isEmpty) return;

    try {
      await SecureStorageService.instance.storePassword(
        SecureStorageService.passwordKey(
          session.serverUrl,
          session.database,
          session.userId,
        ),
        password,
      );
    } catch (e) {}
  }

  /// Secure-storage key of the password of a stored account, or null when
  /// the record lacks its server, database or user id.
  static String? _passwordKeyFor(Map<String, dynamic> accountData) {
    final url = (accountData['url'] ?? accountData['serverUrl'])?.toString();
    final database = accountData['database']?.toString();
    final userId = accountData['userId'] ?? accountData['id'];
    if (url == null || url.isEmpty || database == null || userId == null) {
      return null;
    }
    return SecureStorageService.passwordKey(url, database, userId);
  }

  /// Returns the saved password of [accountData], or null when none is stored.
  ///
  /// Only the server-scoped key is read: the older keys didn't include the
  /// server, so they could hand one server's password to another. Those are
  /// moved across once by [_migrateLegacyPasswordKeys].
  Future<String?> retrievePasswordWithMultiplePatterns(
    Map<String, dynamic> accountData,
  ) async {
    try {
      final key = _passwordKeyFor(accountData);
      if (key == null) return null;
      final password = await SecureStorageService.instance.getPassword(key);
      return password == null || password.isEmpty ? null : password;
    } catch (e) {
      return null;
    }
  }

  /// Preference flag set once [_migrateLegacyPasswordKeys] has finished.
  static const _passwordKeysMigratedFlag = 'scoped_password_keys_migrated';

  /// Moves passwords saved by older versions (keyed by user id or login and
  /// database only) onto the server-scoped keys of the stored accounts, then
  /// deletes every old key. Runs once; the flag is set only if every move
  /// was confirmed, so a failed write is retried on the next start instead
  /// of losing the password.
  Future<void> _migrateLegacyPasswordKeys() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_passwordKeysMigratedFlag) == true) return;

      final storage = SecureStorageService.instance;
      final all = await storage.readAll();
      var ok = true;

      final current = _currentSession;
      final accounts = [
        ..._storedAccounts,
        if (current != null)
          {
            'url': current.serverUrl,
            'database': current.database,
            'userId': current.userId,
            'username': current.userLogin,
          },
      ];
      for (final account in accounts) {
        final key = _passwordKeyFor(account);
        if (key == null || (all[key]?.isNotEmpty ?? false)) continue;
        final legacy = SecureStorageService.legacyPasswordKeys(
          database: account['database']?.toString() ?? '',
          userId: account['userId'] ?? account['id'],
          login: (account['username'] ?? account['email'])?.toString(),
        ).map((k) => all[k]).firstWhere(
              (v) => v != null && v.isNotEmpty,
              orElse: () => null,
            );
        if (legacy == null) continue;
        if (await storage.writeVerified(key, legacy)) {
          all[key] = legacy;
        } else {
          ok = false;
        }
      }
      if (!ok) return;

      // Old-format keys: `password_<id or login>_<db>` (no `|`) and the
      // `session_password_*` copies (moved by AppSessionData.fromPrefs).
      for (final key in all.keys.toList()) {
        final oldAccountKey = key.startsWith('password_') && !key.contains('|');
        if (oldAccountKey || key.startsWith('session_password_')) {
          await storage.deletePassword(key);
        }
      }
      await prefs.setBool(_passwordKeysMigratedFlag, true);
    } catch (_) {
      // Retried on the next start.
    }
  }

  /// Persists [_storedAccounts] to shared preferences, retrying up to three times with a growing delay.
  Future<void> _saveStoredAccountsWithRetry() async {
    int maxRetries = 3;
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        final prefs = await SharedPreferences.getInstance();

        // Each account's session id goes to secure storage; the JSON kept
        // in shared preferences carries everything else.
        final updatedAccountsJson = <String>[];
        for (final account in _storedAccounts) {
          final sessionId = account['sessionId']?.toString() ?? '';
          if (sessionId.isNotEmpty) {
            await SecureStorageService.instance.writeAccountSessionId(
              account,
              sessionId,
            );
          }
          updatedAccountsJson.add(
            jsonEncode(Map<String, dynamic>.from(account)..remove('sessionId')),
          );
        }

        await prefs.setStringList('stored_accounts', updatedAccountsJson);

        return;

        // Success
      } catch (e) {
        if (attempt == maxRetries) {
        } else {
          await Future.delayed(Duration(milliseconds: 100 * attempt));
        }
      }
    }
  }

  /// Removes the stored account at [accountIndex] and its saved password. Out-of-range indexes are ignored.
  Future<void> removeStoredAccount(int accountIndex) async {
    if (accountIndex < 0 || accountIndex >= _storedAccounts.length) {
      return;
    }

    final accountData = _storedAccounts[accountIndex];

    _storedAccounts.removeAt(accountIndex);
    await _saveStoredAccountsWithRetry();
    await SecureStorageService.instance.deleteAccountSessionId(accountData);

    // Nothing on the device could end its session once it is gone, so it is
    // ended on the server now rather than left live in Odoo's Devices. Not
    // the active session, which the app is still using.
    final sessionId = accountData['sessionId']?.toString() ?? '';
    if (sessionId.isNotEmpty &&
        sessionId != await OdooSessionManager.liveSessionId()) {
      unawaited(
        OdooSessionManager.endServerSession(
          serverUrl:
              (accountData['serverUrl'] ?? accountData['url'])?.toString() ??
              '',
          sessionId: sessionId,
        ),
      );
    }

    // Drop the account's saved password too. Leaving it behind orphans a
    // credential in the keychain that nothing can reach any more, and a
    // later account with the same id/login on the same database would
    // silently inherit it.
    await _deleteStoredPasswordFor(accountData);

    notifyListeners();
  }

  /// Deletes the saved password keys (user-id and login based) belonging to [accountData], ignoring failures.
  Future<void> _deleteStoredPasswordFor(
    Map<String, dynamic> accountData,
  ) async {
    try {
      final secureStorage = SecureStorageService.instance;
      final userId = accountData['id'] ?? accountData['userId'];
      final username = accountData['username'] ?? accountData['email'];
      final database = accountData['database'];

      // The scoped key, plus any key an older version used.
      for (final key in <String?>[
        _passwordKeyFor(accountData),
        ...SecureStorageService.legacyPasswordKeys(
          database: database?.toString() ?? '',
          userId: userId,
          login: username?.toString(),
        ).where((k) => !k.startsWith('session_password_')),
      ]) {
        if (key == null) continue;
        await secureStorage.deletePassword(key);
      }
    } catch (e) {
      // Best effort: the account is already gone from the list either way.
    }
  }

  /// Makes [newSession] the active session in both this service and [OdooSessionManager].
  ///
  /// Returns false if the update fails.
  Future<bool> updateSessionDirectly(AppSessionData newSession) async {
    try {
      // Update the current session
      _currentSession = newSession;

      // Update OdooSessionManager
      await OdooSessionManager.updateSession(newSession);

      // Notify listeners
      notifyListeners();

      return true;
    } catch (e) {
      return false;
    }
  }

  /// Switches the active account to [newSession]; returns false if the switch fails.
  Future<bool> switchToAccount(AppSessionData newSession) async {
    return await updateSessionDirectly(newSession);
  }

  /// Legacy method for compatibility with login provider
  Future<void> updateAccountCredentials(
    String username,
    String password,
  ) async {
    if (_currentSession != null) {
      await _storePasswordWithMultiplePatterns(_currentSession!, password);
    }
  }

  /// Removes all stored accounts from shared preferences and memory.
  Future<void> _clearStoredAccountsData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('stored_accounts');
      _storedAccounts = [];
    } catch (e) {}
  }

  /// Deletes every saved password and session id from secure storage,
  /// keeping settings such as App Lock.
  Future<void> _clearPasswordCaches() async {
    try {
      await SecureStorageService.instance.deleteAllCredentials();
    } catch (e) {}
  }

  /// Migrate passwords from SharedPreferences to secure storage
  Future<void> _migratePasswordsToSecureStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Check if migration already done
      if (prefs.getBool('passwords_migrated') == true) {
        return;
      }

      final secureStorage = SecureStorageService.instance;
      var allMoved = true;

      // Each plain-text password is removed from SharedPreferences only once
      // it has been read back from secure storage, and the migration is
      // marked done only when every one of them made it -- a failed write is
      // retried on the next start rather than losing the password.
      final allKeys = prefs.getKeys().toList();
      for (final key in allKeys) {
        if (!key.startsWith('password_')) continue;
        final value = prefs.get(key);
        if (value is! String || value.isEmpty) continue;
        if (await secureStorage.writeVerified(key, value)) {
          await prefs.remove(key);
        } else {
          allMoved = false;
        }
      }

      if (allMoved) await prefs.setBool('passwords_migrated', true);
    } catch (e) {}
  }
}
