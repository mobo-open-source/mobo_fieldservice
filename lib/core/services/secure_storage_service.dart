import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
    for (final key in allKeys.keys) {
      if (key.contains(pattern)) {
        await _storage.delete(key: key);
      }
    }
  }

  /// Clear all stored passwords
  Future<void> clearAll() async {
    await _storage.deleteAll();
  }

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
