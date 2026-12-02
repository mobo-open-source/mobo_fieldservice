import 'package:mobo_feild_service/core/utils/odoo_binary_normalizer.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/appsession.dart';
import '../utils/server_url_utils.dart';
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
    );

    // Load current session
    _currentSession = await OdooSessionManager.getCurrentSession();

    // Load stored accounts
    await _loadStoredAccounts();

    // Migrate passwords from SharedPreferences to secure storage
    await _migratePasswordsToSecureStorage();

    // Auto-store current session if not already stored
    if (_currentSession != null) {
      await _autoStoreCurrentSession();
    }

    _isInitialized = true;
    notifyListeners();
  }

  /// Replaces the active session with [newSession] and notifies listeners.
  void updateSession(AppSessionData newSession) {
    _currentSession = newSession;
    notifyListeners();
  }

  /// Drops the in-memory active session and notifies listeners.
  void clearSession() {
    _currentSession = null;
    notifyListeners();
  }

  /// Signs out: ends the backend session, then removes all stored accounts and saved passwords.
  ///
  /// Errors are swallowed so logout always completes from the caller's point of view.
  Future<void> logout() async {
    try {
      // Clear the session on the backend
      await OdooSessionManager.logout();

      // Clear stored accounts for privacy
      await _clearStoredAccountsData();

      // Clear password caches
      await _clearPasswordCaches();

      // Clear session service state
      clearSession();
    } catch (e, stackTrace) {}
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
      await storeAccount(_currentSession!, '');

      // Store with empty password initially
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
        // "Add Account"/"Switch Account" flow (its `_lastAuthTime`/
        // `_client` aren't necessarily updated in lockstep with
        // `_cachedSession`). Using the shared client here risked reading
        // this call's `[session.userId]` under the wrong identity and
        // caching the WRONG account's photo into `imageBase64` below —
        // permanently, since it's what every future switch-account list
        // render reads first. Mirrors the pattern already used by
        // `OdooSessionManager.checkUserAccess`.
        final client = OdooClient(
          session.serverUrl,
          sessionId: session.odooSession,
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
        'sessionId': session.sessionId,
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

  /// Saves [password] in secure storage under both the user-id and login based keys used for later lookup.
  Future<void> _storePasswordWithMultiplePatterns(
    AppSessionData session,
    String password,
  ) async {
    if (password.isEmpty) return;

    try {
      final secureStorage = SecureStorageService.instance;

      // Store password with multiple patterns for reliable retrieval
      await secureStorage.storePassword(
        'password_${session.userId}_${session.database}',
        password,
      );
      await secureStorage.storePassword(
        'password_${session.userLogin}_${session.database}',
        password,
      );
    } catch (e) {}
  }

  /// Looks up the saved password for [accountData] by its user id, then by its login. Returns null when none is stored.
  Future<String?> retrievePasswordWithMultiplePatterns(
    Map<String, dynamic> accountData,
  ) async {
    try {
      final secureStorage = SecureStorageService.instance;
      final userId = accountData['id'] ?? accountData['userId'];
      final username = accountData['username'] ?? accountData['email'];
      final database = accountData['database'];

      // Try multiple password patterns in secure storage
      List<String> passwordKeys = [
        'password_${userId}_$database',
        'password_${username}_$database',
      ];

      // Try each password key pattern
      for (String key in passwordKeys) {
        final password = await secureStorage.getPassword(key);
        if (password != null && password.isNotEmpty) {
          return password;
        }
      }

      return null;
    } catch (e) {
      return null;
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

      // Mirrors the write patterns in _storePasswordWithMultiplePatterns.
      for (final key in <String?>[
        userId == null ? null : 'password_${userId}_$database',
        username == null ? null : 'password_${username}_$database',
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

  /// Clears every password from secure storage.
  Future<void> _clearPasswordCaches() async {
    try {
      // Clear all passwords from secure storage
      await SecureStorageService.instance.clearAll();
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
      int migratedCount = 0;

      // Migrate all password keys from SharedPreferences
      final allKeys = prefs.getKeys();
      for (final key in allKeys) {
        if (key.startsWith('password_')) {
          final password = prefs.getString(key);
          if (password != null && password.isNotEmpty) {
            await secureStorage.storePassword(key, password);
            await prefs.remove(key);
            migratedCount++;
          }
        }
      }

      // Mark migration as complete
      await prefs.setBool('passwords_migrated', true);
    } catch (e) {}
  }
}
