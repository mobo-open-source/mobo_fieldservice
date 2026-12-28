import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:mobo_feild_service/features/login/services/odoo_server_database.dart';
import 'package:mobo_feild_service/features/profile/providers/profile_provider.dart';
import 'package:mobo_feild_service/features/settings/providers/settings_provider.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A signed-in Odoo session for [database].
OdooSession _session(String database) => OdooSession(
  id: 'sid',
  userId: 2,
  partnerId: 3,
  companyId: 1,
  allowedCompanies: [Company(id: 1, name: 'My Company')],
  userLogin: 'admin',
  userName: 'Administrator',
  userLang: 'en_US',
  userTz: 'UTC',
  isSystem: true,
  dbName: database,
  serverVersion: '18',
);

/// What a signed-in device holds: a session and the database last signed
/// into on its server.
Future<void> _signedIn() async {
  SharedPreferences.setMockInitialValues({
    'isLoggedIn': true,
    'serverUrl': 'https://erp.example.com',
    'database': 'main',
    'userId': 2,
    'userLogin': 'admin',
  });
  await OdooServerDatabase.rememberDatabase('https://erp.example.com', 'main');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  test('a sign-in records the database for its server', () async {
    final session = _session('main');

    // The sign-in that a two-factor code or a stored session id completes.
    await OdooSessionManager.saveSessionFromExistingSession(
      OdooClient('https://erp.example.com', sessionId: session),
      session,
      'https://erp.example.com/',
      'secret',
    );

    expect(
      await OdooServerDatabase.rememberedDatabase('erp.example.com'),
      'main',
    );
  });

  test('logout keeps the database last signed into', () async {
    await _signedIn();

    await ProfileProvider().logout();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('isLoggedIn'), isNull);
    expect(prefs.getString('serverUrl'), isNull);
    expect(
      await OdooServerDatabase.rememberedDatabase('erp.example.com'),
      'main',
    );
  });

  test('clearing the cache keeps the database last signed into', () async {
    await _signedIn();

    await SettingsProvider().clearCache();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('isLoggedIn'), isNull);
    expect(
      await OdooServerDatabase.rememberedDatabase('erp.example.com'),
      'main',
    );
  });
}
