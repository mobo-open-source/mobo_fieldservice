import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/models/appsession.dart';
import 'package:mobo_feild_service/core/services/secure_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shared-preferences values of a logged-in session.
Map<String, Object> _loggedIn({
  String url = 'https://a.example.com',
  String db = 'db1',
  int uid = 2,
  String login = 'admin',
}) => {
  'isLoggedIn': true,
  'serverUrl': url,
  'database': db,
  'userId': uid,
  'userLogin': login,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final storage = SecureStorageService.instance;

  test('password key is scoped to server, database and user', () {
    final a = SecureStorageService.passwordKey('https://A.example.com/', 'db1', 2);
    final b = SecureStorageService.passwordKey('https://b.example.com', 'db1', 2);
    expect(a, 'password_https://a.example.com|db1|2');
    expect(a, isNot(b));
  });

  test('legacy session password moves to the scoped key', () async {
    SharedPreferences.setMockInitialValues(_loggedIn());
    FlutterSecureStorage.setMockInitialValues({
      SecureStorageService.currentSessionIdKey: 'sid',
      'session_password_2': 'secret',
      'session_password_username_admin': 'secret',
    });

    final session = await AppSessionData.fromPrefs();
    expect(session, isNotNull);
    expect(session!.password, 'secret');

    final all = await storage.readAll();
    expect(
      all[SecureStorageService.passwordKey('https://a.example.com', 'db1', 2)],
      'secret',
    );
    expect(all.containsKey('session_password_2'), isFalse);
    expect(all.containsKey('session_password_username_admin'), isFalse);
  });

  test('session restores from the session id without a password', () async {
    SharedPreferences.setMockInitialValues(_loggedIn());
    FlutterSecureStorage.setMockInitialValues({
      SecureStorageService.currentSessionIdKey: 'sid',
    });

    final session = await AppSessionData.fromPrefs();
    expect(session, isNotNull);
    expect(session!.sessionId, 'sid');
    expect(session.password, '');
  });

  test('same login on another server never gets this password', () async {
    SharedPreferences.setMockInitialValues(
      _loggedIn(url: 'https://b.example.com'),
    );
    FlutterSecureStorage.setMockInitialValues({
      SecureStorageService.currentSessionIdKey: 'sid',
      SecureStorageService.passwordKey('https://a.example.com', 'db1', 2): 'a-pass',
    });

    final session = await AppSessionData.fromPrefs();
    expect(session!.password, '');
  });

  test('deleteAllCredentials keeps settings', () async {
    FlutterSecureStorage.setMockInitialValues({
      SecureStorageService.currentSessionIdKey: 'sid',
      SecureStorageService.passwordKey('https://a.example.com', 'db1', 2): 'p',
      'password_2_db1': 'old',
      'session_password_2': 'old',
      'account_session_id_https://a.example.com_db1_2': 'sid2',
      'biometric_enabled': 'true',
    });

    await storage.deleteAllCredentials();
    expect(await storage.readAll(), {'biometric_enabled': 'true'});
  });
}
