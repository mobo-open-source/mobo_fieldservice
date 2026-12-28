import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/exceptions/app_exceptions.dart';
import 'package:mobo_feild_service/core/models/appsession.dart';
import 'package:mobo_feild_service/core/services/connectivity_service.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:mobo_feild_service/core/services/session_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A session Odoo has ended must stay ended in the app.
///
/// Odoo's Preferences → Devices → Log out deletes the device's session, and a
/// new `db_name` makes the server drop sessions of the old database. The app
/// used to answer the resulting failure by signing in again with the saved
/// password, so the browser was logged out and the app carried on.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousOverrides;
  late _Odoo odoo;
  final rejections = <String>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    // Real sockets: the test binding answers every request with a 400.
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    await OdooSessionManager.logout();
    odoo = await _Odoo.start();
    rejections.clear();
    OdooSessionManager.onSessionRejected = rejections.add;
  });

  tearDown(() async {
    OdooSessionManager.onSessionRejected = null;
    await odoo.close();
    HttpOverrides.global = previousOverrides;
  });

  /// Signs the device in, with a saved password, so a quiet re-login would
  /// be possible. It must not happen.
  Future<AppSessionData> signIn({String id = 'sid'}) async {
    final data = AppSessionData(
      odooSession: _session(id, 'demo'),
      password: 'secret',
      serverUrl: odoo.url,
      database: 'demo',
    );
    await data.saveToPrefs();
    return data;
  }

  Future<dynamic> readUser() => OdooSessionManager.safeCallKwWithoutCompany({
    'model': 'res.users',
    'method': 'read',
    'args': [
      [2],
      ['id'],
    ],
    'kwargs': {},
  });

  group('a call on a session the server ended', () {
    test('signs out, and never signs in again by password', () async {
      await signIn();
      odoo.callKw = _Answer.sessionExpired;
      odoo.sessionInfo = _Answer.sessionExpired;

      await expectLater(readUser(), throwsA(isA<AuthException>()));

      expect(rejections, ['Your session has expired. Please sign in again.']);
      expect(await OdooSessionManager.getCurrentSession(), isNull);
      expect(odoo.paths, isNot(contains('/web/session/authenticate')));
      // The server already ended it: nothing to end again.
      await _settle();
      expect(odoo.destroyed, isEmpty);
    });

    test(
      'a 404 page once db_name moved the server is an ended session',
      () async {
        await signIn();
        odoo.callKw = _Answer.notFoundPage;
        odoo.sessionInfo = _Answer.notFoundPage;

        await expectLater(readUser(), throwsA(isA<AuthException>()));
        expect(rejections, hasLength(1));
        expect(odoo.paths, isNot(contains('/web/session/authenticate')));
      },
    );

    test('a 404 page while Odoo has no database keeps the session', () async {
      await signIn();
      odoo.callKw = _Answer.notFoundPage;
      odoo.sessionInfo = _Answer.notFoundPage;
      odoo.healthy = false;

      await expectLater(readUser(), throwsA(isA<ServerUnreachableException>()));
      expect(rejections, isEmpty);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
    });

    test('concurrent failures sign out once', () async {
      await signIn();
      odoo.callKw = _Answer.sessionExpired;
      odoo.sessionInfo = _Answer.sessionExpired;

      final calls = [readUser(), readUser(), readUser()];
      for (final call in calls) {
        await expectLater(call, throwsA(isA<AuthException>()));
      }
      expect(rejections, hasLength(1));
      expect(
        odoo.paths.where((p) => p == '/web/session/get_session_info'),
        hasLength(1),
      );
    });
  });

  group('a call that only looked like an ended session', () {
    test('is retried once when the session still holds', () async {
      await signIn();
      odoo.callKw = _Answer.sessionExpiredOnce;

      expect(await readUser(), [
        {'id': 2},
      ]);
      expect(rejections, isEmpty);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
      expect(odoo.paths, contains('/web/session/get_session_info'));
      expect(odoo.paths, isNot(contains('/web/session/authenticate')));
    });

    test('an unreachable server keeps the session', () async {
      await signIn();
      odoo.callKw = _Answer.sessionExpired;
      odoo.sessionInfo = _Answer.unreachable;

      await expectLater(readUser(), throwsA(isNot(isA<AuthException>())));
      expect(rejections, isEmpty);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
    });

    test('a proxy saying Odoo is down keeps the session', () async {
      await signIn();
      odoo.callKw = _Answer.badGateway;
      odoo.sessionInfo = _Answer.badGateway;

      await expectLater(readUser(), throwsA(isNot(isA<AuthException>())));
      expect(rejections, isEmpty);
      expect(await OdooSessionManager.getCurrentSession(), isNotNull);
    });

    test('an ordinary server error is not a session problem', () async {
      await signIn();
      odoo.callKw = _Answer.serverError;

      await expectLater(readUser(), throwsA(isA<OdooException>()));
      expect(odoo.paths, isNot(contains('/web/session/get_session_info')));
      expect(rejections, isEmpty);
    });
  });

  group('verifySession, for the app coming back to the foreground', () {
    test('signs out when the session was ended', () async {
      await signIn();
      odoo.sessionInfo = _Answer.sessionExpired;

      await OdooSessionManager.verifySession();
      expect(rejections, hasLength(1));
      expect(await OdooSessionManager.getCurrentSession(), isNull);
    });

    test('does nothing while the session holds', () async {
      await signIn();

      await OdooSessionManager.verifySession();
      expect(rejections, isEmpty);
    });

    test('does nothing when no one is signed in', () async {
      await OdooSessionManager.verifySession();
      expect(odoo.paths, isEmpty);
      expect(rejections, isEmpty);
    });
  });

  group('logout ends the sessions in Odoo', () {
    test('the active one under the id Odoo rotated it to, and the saved '
        'accounts it forgets', () async {
      final active = await signIn();
      final sessions = SessionService.instance;
      await sessions.storeAccount(active, 'secret');
      await sessions.storeAccount(
        AppSessionData(
          odooSession: _session('other-sid', 'other'),
          password: '',
          serverUrl: odoo.url,
          database: 'other',
        ),
        '',
        markAsCurrent: false,
      );
      odoo.setCookie = 'session_id=rotated-sid; HttpOnly; Path=/';
      await readUser();
      odoo.setCookie = null;

      await sessions.logout();
      await _settle(until: () => odoo.destroyed.length >= 2);

      expect(
        odoo.destroyed,
        unorderedEquals(['session_id=rotated-sid', 'session_id=other-sid']),
      );
    });

    test('removing a saved account ends its session', () async {
      final active = await signIn();
      final sessions = SessionService.instance;
      await sessions.storeAccount(active, 'secret');
      await sessions.storeAccount(
        AppSessionData(
          odooSession: _session('other-sid', 'other'),
          password: '',
          serverUrl: odoo.url,
          database: 'other',
        ),
        '',
        markAsCurrent: false,
      );

      final index = sessions.storedAccounts.indexWhere(
        (a) => a['database'] == 'other',
      );
      await sessions.removeStoredAccount(index);
      await _settle(until: () => odoo.destroyed.isNotEmpty);

      expect(odoo.destroyed, ['session_id=other-sid']);
      await sessions.logout();
    });
  });
}

/// Lets fire-and-forget requests reach the server: until [until] holds, or
/// for a moment when there is nothing to wait for.
Future<void> _settle({bool Function()? until}) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  if (until == null) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return;
  }
  while (!until() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A signed-in Odoo session [id] on [database].
OdooSession _session(String id, String database) => OdooSession(
  id: id,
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
  serverVersion: '19',
);

enum _Answer {
  ok,
  sessionExpired,
  sessionExpiredOnce,
  notFoundPage,
  badGateway,
  serverError,
  unreachable,
}

/// A local stand-in for Odoo.
class _Odoo {
  _Odoo._(this._server) {
    _server.listen(_handle);
  }

  static Future<_Odoo> start() async =>
      _Odoo._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  String get url => 'http://127.0.0.1:${_server.port}';

  _Answer callKw = _Answer.ok;
  _Answer sessionInfo = _Answer.ok;

  /// Whether Odoo can reach its database, as its health page tells.
  bool healthy = true;

  /// `Set-Cookie` header to attach to `call_kw` answers.
  String? setCookie;

  final paths = <String>[];

  /// `Cookie` header of every `/web/session/destroy` request.
  final destroyed = <String?>[];

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    await utf8.decoder.bind(request).join();
    final path = request.uri.path;
    paths.add(path);
    if (path == '/web/session/destroy') {
      destroyed.add(request.headers.value('cookie'));
      return _json(request, {'result': null});
    }
    if (path == '/web/session/get_session_info') {
      return _answer(request, sessionInfo, {'uid': 2, 'db': 'demo'});
    }
    if (path.startsWith('/web/dataset/call_kw')) {
      final answer = callKw;
      if (answer == _Answer.sessionExpiredOnce) callKw = _Answer.ok;
      return _answer(request, answer, [
        {'id': 2},
      ], setCookie: setCookie);
    }
    if (path == '/web/health') {
      request.response
        ..statusCode = healthy ? 200 : 500
        ..write(jsonEncode({'status': healthy ? 'pass' : 'fail'}));
      return request.response.close();
    }
    request.response.statusCode = 404;
    await request.response.close();
  }

  Future<void> _answer(
    HttpRequest request,
    _Answer answer,
    Object result, {
    String? setCookie,
  }) async {
    switch (answer) {
      case _Answer.ok:
        return _json(request, {'result': result}, setCookie: setCookie);
      case _Answer.sessionExpired:
      case _Answer.sessionExpiredOnce:
        return _json(request, {
          'error': {'code': 100, 'message': 'Odoo Session Expired'},
        }, setCookie: 'session_id=anonymous-sid; HttpOnly; Path=/');
      case _Answer.notFoundPage:
        request.response
          ..statusCode = 404
          ..headers.contentType = ContentType.html
          ..write('<html><body>404 Not Found</body></html>');
        await request.response.close();
      case _Answer.badGateway:
        request.response
          ..statusCode = 502
          ..headers.contentType = ContentType.html
          ..write('<html><head><title>502 Bad Gateway</title></head></html>');
        await request.response.close();
      case _Answer.serverError:
        return _json(request, {
          'error': {
            'code': 200,
            'message': 'Odoo Server Error',
            'data': {'message': 'You can only enter positive quantities.'},
          },
        });
      case _Answer.unreachable:
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
    }
  }

  Future<void> _json(
    HttpRequest request,
    Map<String, dynamic> body, {
    String? setCookie,
  }) async {
    request.response.headers.contentType = ContentType.json;
    if (setCookie != null) {
      request.response.headers.set('set-cookie', setCookie);
    }
    request.response.write(jsonEncode({'jsonrpc': '2.0', 'id': 1, ...body}));
    await request.response.close();
  }
}
