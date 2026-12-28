import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/exceptions/app_exceptions.dart';
import 'package:mobo_feild_service/core/models/appsession.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:mobo_feild_service/features/login/services/odoo_server_database.dart';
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

/// A local stand-in for Odoo that answers every request with [error].
Future<HttpServer> _odoo(Map<String, dynamic> error) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await utf8.decoder.bind(request).join();
    request.response
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'jsonrpc': '2.0', 'id': null, 'error': error}));
    await request.response.close();
  });
  return server;
}

/// A local stand-in for a healthy Odoo that no longer serves the session's
/// database (`db_name` / `dbfilter`): a 404 for everything but its health page.
Future<HttpServer> _odooWithoutTheDatabase() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    await utf8.decoder.bind(request).join();
    if (request.uri.path == '/web/health') {
      request.response.write(jsonEncode({'status': 'pass'}));
    } else {
      request.response.statusCode = 404;
    }
    await request.response.close();
  });
  return server;
}

/// Signs the device in to `old_db` on [url], as it was before the server's
/// database changed.
Future<AppSessionData> _signedInTo(String url) async {
  final data = AppSessionData(
    odooSession: _session('old_db'),
    password: 'secret',
    serverUrl: url,
    database: 'old_db',
  );
  await data.saveToPrefs();
  await OdooServerDatabase.rememberDatabase(url, 'old_db');
  return data;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousOverrides;
  final rejections = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    // Real sockets: the test binding answers every request with a 400.
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    rejections.clear();
    OdooSessionManager.onSessionRejected = rejections.add;
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
    OdooSessionManager.onSessionRejected = null;
  });

  test(
    'a database the server no longer serves signs the account out',
    () async {
      final server = await _odooWithoutTheDatabase();
      addTearDown(() => server.close(force: true));
      final url = 'http://127.0.0.1:${server.port}';
      final session = await _signedInTo(url);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);

      await expectLater(
        OdooSessionManager.renewSession(
          OdooClient(url, sessionId: session.odooSession),
          session,
        ),
        throwsA(
          isA<AuthException>().having(
            (e) => e.message,
            'message',
            OdooSessionManager.sessionRejectedMessage,
          ),
        ),
      );

      expect(rejections, [OdooSessionManager.sessionRejectedMessage]);
      expect(await OdooSessionManager.getCurrentSession(), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('isLoggedIn'), isNull);
      // The next sign-in still knows the server.
      expect(await OdooServerDatabase.rememberedDatabase(url), 'old_db');
    },
  );

  test('a fault of Odoo\'s own keeps the session', () async {
    final server = await _odoo({
      'code': 200,
      'message': 'Odoo Server Error',
      'data': {
        'name': 'psycopg2.OperationalError',
        'message': 'The database is starting up',
      },
    });
    addTearDown(() => server.close(force: true));
    final url = 'http://127.0.0.1:${server.port}';
    final session = await _signedInTo(url);

    await expectLater(
      OdooSessionManager.renewSession(
        OdooClient(url, sessionId: session.odooSession),
        session,
      ),
      throwsA(isNot(isA<AuthException>())),
    );
    expect(rejections, isEmpty);
    expect(await OdooSessionManager.getCurrentSession(), isNotNull);
  });

  test('a server that cannot be reached keeps the session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}';
    await server.close(force: true);
    final session = await _signedInTo(url);

    await expectLater(
      OdooSessionManager.renewSession(
        OdooClient(url, sessionId: session.odooSession),
        session,
      ),
      throwsA(isNot(isA<AuthException>())),
    );
    expect(rejections, isEmpty);
    expect(await OdooSessionManager.getCurrentSession(), isNotNull);
  });
}
