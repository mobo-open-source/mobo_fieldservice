import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:mobo_feild_service/features/login/providers/login_provider.dart';
import 'package:mobo_feild_service/features/login/services/odoo_server_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'https://erp.example.com';

/// Odoo's sign-in form on a server that picks its own database.
const _loginForm =
    '<form method="post"><input type="hidden" name="csrf_token" '
    'value="token"/></form>';

/// `get_session_info` for the session the login form signed in.
const _sessionInfo = {
  'uid': 2,
  'partner_id': 3,
  'username': 'admin',
  'name': 'Administrator',
  'db': 'main',
  'is_system': true,
  'server_version': '18.0',
  'server_version_info': [18, 0, 0, 'final', 0, ''],
  'user_context': {'lang': 'en_US', 'tz': 'UTC', 'uid': 2},
  'user_companies': {
    'current_company': 1,
    'allowed_companies': {
      '1': {'id': 1, 'name': 'My Company'},
    },
  },
};

/// A request the fake server received.
class _Call {
  _Call(this.method, this.path, this.cookie, this.body);

  final String method;
  final String path;
  final String? cookie;
  final String body;
}

/// One answer of the fake server.
class _Reply {
  const _Reply(this.status, [this.body = '', this.headers = const {}]);

  final int status;
  final String body;
  final Map<String, String> headers;
}

String _json(Object? result) =>
    jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': result});

/// A fake Odoo server that hides its database list and picks `main`. The
/// login form opens session `page` and signs it in as `signed`.
class _Server {
  _Server({this.twoFactor = false});

  final bool twoFactor;
  final calls = <_Call>[];

  int count(String method, String path) =>
      calls.where((c) => c.method == method && c.path == path).length;

  _Reply answer(_Call call) {
    calls.add(call);
    switch (call.path) {
      case '/web/login':
        if (call.method == 'GET') {
          return const _Reply(200, _loginForm, {
            'set-cookie': 'session_id=page; Path=/; HttpOnly',
          });
        }
        if (!call.body.contains('password=secret')) {
          return const _Reply(
            200,
            '<p class="alert alert-danger">Wrong login/password</p>',
          );
        }
        return _Reply(303, '', {
          'location': twoFactor ? '/web/login/totp' : '/odoo',
          'set-cookie': 'session_id=signed; Path=/; HttpOnly',
        });
      case '/web/session/get_session_info':
        return call.cookie == 'session_id=signed'
            ? _Reply(200, _json(_sessionInfo))
            : _Reply(200, _json(null));
      case '/web/session/authenticate':
      case '/web/session/destroy':
        return _Reply(200, _json(null));
    }
    if (call.path.startsWith('/web/dataset/call_kw')) {
      final params = (jsonDecode(call.body) as Map)['params'] as Map;
      switch (params['method']) {
        case 'read':
          return _Reply(
            200,
            _json([
              {
                'id': 2,
                'name': 'Administrator',
                'company_id': [1, 'My Company'],
                'company_ids': [1],
                'image_1920': false,
              },
            ]),
          );
        case 'has_group':
          return _Reply(200, _json(true));
        case 'search_read':
          if (params['model'] == 'ir.module.module') {
            return _Reply(
              200,
              _json([
                {'name': 'industry_fsm'},
                {'name': 'hr_attendance'},
              ]),
            );
          }
      }
      return _Reply(200, _json([]));
    }
    return const _Reply(404);
  }
}

class _Overrides extends HttpOverrides {
  _Overrides(this.server);

  final _Server server;

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(server);
}

class _Client implements HttpClient {
  _Client(this.server);

  final _Server server;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(server, method, url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _Request(server, 'POST', url);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.server, this.method, this.url);

  final _Server server;
  @override
  final String method;
  final Uri url;
  final _body = <int>[];

  @override
  final _RequestHeaders headers = _RequestHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) =>
      stream.forEach(_body.addAll);

  @override
  Future<HttpClientResponse> close() async => _Response(
    server.answer(
      _Call(method, url.path, headers.values['cookie'], utf8.decode(_body)),
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RequestHeaders implements HttpHeaders {
  final values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name.toLowerCase()] = value.toString();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ResponseHeaders implements HttpHeaders {
  _ResponseHeaders(this.values);

  final Map<String, String> values;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach((name, value) => action(name, [value]));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.reply) : headers = _ResponseHeaders(reply.headers);

  final _Reply reply;

  @override
  final HttpHeaders headers;

  @override
  int get statusCode => reply.status;

  @override
  String get reasonPhrase => '';

  @override
  int get contentLength => -1;

  @override
  bool get isRedirect => false;

  @override
  bool get persistentConnection => false;

  @override
  List<RedirectInfo> get redirects => const [];

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream.value(utf8.encode(reply.body)).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousOverrides;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    previousOverrides = HttpOverrides.current;
  });

  tearDown(() => HttpOverrides.global = previousOverrides);

  _Server serve({bool twoFactor = false}) {
    final server = _Server(twoFactor: twoFactor);
    HttpOverrides.global = _Overrides(server);
    return server;
  }

  /// The credentials step for a server that picks its own database, with
  /// [password] typed in; [context] is its form's.
  Future<(LoginProvider, BuildContext)> credentials(
    WidgetTester tester, {
    String password = 'secret',
  }) async {
    final provider = LoginProvider();
    provider.urlController.text = 'erp.example.com';
    provider.emailController.text = 'admin';
    provider.passwordController.text = password;
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Form(
          key: provider.formKey,
          child: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return (provider, context);
  }

  group('Signing in on a server that picks its own database', () {
    testWidgets('signs in once, through the login form', (tester) async {
      final server = serve();
      final (provider, context) = await credentials(tester);

      final result = await tester.runAsync(() async {
        final resolution = await provider.resolveServerDatabase();
        expect(resolution, ServerDatabaseResolution.resolved);
        return provider.login(context);
      });

      expect(result, LoginResult.success, reason: provider.errorMessage);
      expect(server.count('POST', '/web/login'), 1);
      expect(server.count('POST', '/web/session/authenticate'), 0);
      expect(server.count('POST', '/web/session/destroy'), 0);
      final authenticated = server.calls.where(
        (c) => c.path.startsWith('/web/dataset/call_kw'),
      );
      expect(authenticated, isNotEmpty);
      expect(authenticated.map((c) => c.cookie).toSet(), {'session_id=signed'});
    });

    testWidgets('keeps the login-form session and its database', (
      tester,
    ) async {
      serve();
      final (provider, context) = await credentials(tester);

      await tester.runAsync(() async {
        await provider.resolveServerDatabase();
        await provider.login(context);
      });

      final session = await OdooSessionManager.getCurrentSession();
      expect(session?.sessionId, 'signed');
      expect(session?.database, 'main');
      expect(session?.userId, 2);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('lastDatabase'), 'main');
      expect(await OdooServerDatabase.rememberedDatabase(_url), 'main');
    });

    testWidgets("a refused password shows Odoo's reason", (tester) async {
      final server = serve();
      final (provider, _) = await credentials(tester, password: 'wrong');

      final resolution = await tester.runAsync(provider.resolveServerDatabase);

      expect(resolution, ServerDatabaseResolution.failed);
      expect(
        provider.errorMessage,
        'Incorrect email or password. Please check your login credentials.',
      );
      expect(await provider.takeServerDatabaseSession(), isNull);
      expect(server.count('POST', '/web/session/authenticate'), 0);
    });

    testWidgets('two-factor accounts go on to their code', (tester) async {
      final server = serve(twoFactor: true);
      final (provider, _) = await credentials(tester);

      final resolution = await tester.runAsync(provider.resolveServerDatabase);

      expect(resolution, ServerDatabaseResolution.twoFactorRequired);
      expect(provider.pendingTwoFactorSessionId, 'signed');
      expect(server.count('POST', '/web/session/authenticate'), 0);
      expect(server.count('POST', '/web/session/destroy'), 0);
    });

    testWidgets('adding the account takes the session over too', (
      tester,
    ) async {
      final server = serve();
      final (provider, _) = await credentials(tester);

      final added = await tester.runAsync(() async {
        await provider.resolveServerDatabase();
        final signedIn = await provider.takeServerDatabaseSession();
        final accessError = await OdooSessionManager.checkUserAccess(
          serverUrl: _url,
          database: provider.database!,
          username: 'admin',
          password: 'secret',
          signedInSession: signedIn,
        );
        expect(accessError, isNull);
        return OdooSessionManager.authenticate(
          serverUrl: _url,
          database: provider.database!,
          username: 'admin',
          password: 'secret',
          signedInSession: signedIn,
        );
      });

      expect(added?.sessionId, 'signed');
      expect(added?.database, 'main');
      expect(server.count('POST', '/web/login'), 1);
      expect(server.count('POST', '/web/session/authenticate'), 0);
      expect(server.count('POST', '/web/session/destroy'), 0);
    });
  });
}
