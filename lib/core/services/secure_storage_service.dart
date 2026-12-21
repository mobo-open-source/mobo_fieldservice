import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/server_url_utils.dart';

/// Service for securely storing sensitive data like passwords
/// Uses platform-specific secure storage (Keychain on iOS, Keystore on Android)
class SecureStorageService {
  /// Singleton accessor for the secure storage service.
  static final SecureStorageService instance = SecureStorageService._internal();
  SecureStorageService._internal();

  /// Underlying secure storage; uses encrypted shared preferences on Android and first-unlock keychain accessibility on iOS.
  final FlutterSecureStorage _storage = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  /// Store a password securely
  Future<void> storePassword(String key, String password) async {
    if (password.isEmpty) return;
    await _storage.write(key: key, value: password);
  }

  /// Retrieve a password securely
  Future<String?> getPassword(String key) async {
    return await _storage.read(key: key);
  }

  /// Delete a specific password
  Future<void> deletePassword(String key) async {
    await _storage.delete(key: key);
  }

  /// Delete multiple passwords by pattern
  Future<void> deletePasswordsByPattern(String pattern) async {
    final allKeys = await _storage.readAll();
    for (final key in allKeys.keys.toList()) {
      if (key.contains(pattern)) {
        await _storage.delete(key: key);
      }
    }
  }

  /// Erases everything in secure storage, settings included. Prefer
  /// [deleteAllCredentials], which keeps settings such as App Lock.
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }

  /// Key of an account's saved password, scoped to its server, database and
  /// user id. Two accounts with the same login on different servers or
  /// databases (e.g. `admin`) therefore never share or overwrite a password.
  static String passwordKey(
    String serverUrl,
    String database,
    Object userId,
  ) =>
      'password_${normalizeServerUrl(serverUrl)}|$database|$userId';

  /// Older password keys for the same account, kept only to migrate and
  /// delete them: they were scoped by user id or login without the server.
  static List<String> legacyPasswordKeys({
    required String database,
    Object? userId,
    String? login,
  }) => [
    if (userId != null) 'password_${userId}_$database',
    if (login != null && login.isNotEmpty) 'password_${login}_$database',
    if (userId != null) 'session_password_$userId',
    if (login != null && login.isNotEmpty) 'session_password_username_$login',
  ];

  /// Whether [key] holds a credential (a password or a session id) rather
  /// than a setting.
  static bool isCredentialKey(String key) =>
      key.startsWith('password_') ||
      key.startsWith('session_password_') ||
      key.startsWith('account_session_id_') ||
      key == currentSessionIdKey;

  /// Deletes every saved password and session id, for every account, and
  /// keeps settings (see [writeSetting]).
  Future<void> deleteAllCredentials() async {
    final keys = (await _storage.readAll()).keys.toList();
    for (final key in keys) {
      if (isCredentialKey(key)) await _storage.delete(key: key);
    }
  }

  /// Writes [value] under [key] and reads it back. Returns true only if the
  /// value is really stored, so a caller can safely delete the copy it is
  /// migrating from.
  Future<bool> writeVerified(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
      return await _storage.read(key: key) == value;
    } catch (_) {
      return false;
    }
  }

  /// A copy of every key and value in secure storage.
  Future<Map<String, String>> readAll() async =>
      Map.of(await _storage.readAll());

  /// Key of the active session's Odoo `session_id` cookie.
  static const currentSessionIdKey = 'session_id_current';

  /// Key of a stored (switchable) account's `session_id`, scoped to its
  /// server, database and user so two accounts never share one.
  static String accountSessionIdKey(Map<String, dynamic> account) {
    final url = account['url'] ?? account['serverUrl'] ?? '';
    return 'account_session_id_${url}_${account['database']}_${account['userId']}';
  }

  /// Saves the active session's `session_id`. A session id grants the same
  /// access as the password, so it is kept here rather than in plain
  /// shared preferences.
  Future<void> writeSessionId(String sessionId) async {
    if (sessionId.isEmpty) return;
    await _storage.write(key: currentSessionIdKey, value: sessionId);
  }

  /// Returns the active session's saved `session_id`, or null.
  Future<String?> readSessionId() => _storage.read(key: currentSessionIdKey);

  /// Forgets the active session's `session_id` (logout / account switch).
  Future<void> deleteSessionId() => _storage.delete(key: currentSessionIdKey);

  /// Saves a stored account's `session_id` under [accountSessionIdKey].
  Future<void> writeAccountSessionId(
    Map<String, dynamic> account,
    String sessionId,
  ) async {
    if (sessionId.isEmpty) return;
    await _storage.write(key: accountSessionIdKey(account), value: sessionId);
  }

  /// Returns a stored account's saved `session_id`, or null.
  Future<String?> readAccountSessionId(Map<String, dynamic> account) =>
      _storage.read(key: accountSessionIdKey(account));

  /// Forgets a stored account's `session_id` (account removed).
  Future<void> deleteAccountSessionId(Map<String, dynamic> account) =>
      _storage.delete(key: accountSessionIdKey(account));

  /// Reads a small setting kept here so it can't be changed by editing the
  /// app's plain preferences file; null when it was never written.
  Future<String?> readSetting(String key) => _storage.read(key: key);

  /// Saves a small setting (see [readSetting]).
  Future<void> writeSetting(String key, String value) =>
      _storage.write(key: key, value: value);

  /// Check if a password exists for a key
  Future<bool> hasPassword(String key) async {
    final value = await _storage.read(key: key);
    return value != null && value.isNotEmpty;
  }
}
