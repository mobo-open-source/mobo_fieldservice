import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/login/pages/login_layout.dart';
import 'package:mobo_feild_service/features/login/pages/server_setup_screen.dart';
import 'package:mobo_feild_service/features/login/providers/login_provider.dart';
import 'package:mobo_feild_service/features/login/services/odoo_server_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Odoo's answer to `/web/database/list` with `list_db = False`.
const _accessDenied =
    '{"jsonrpc": "2.0", "id": 1, "error": {"code": 200, '
    '"message": "Odoo Server Error", "data": '
    '{"name": "odoo.exceptions.AccessDenied", "message": '
    '"Database management functions blocked, admin disabled database '
    'listing."}}}';

/// Odoo's sign-in form, as `/web/login` renders it when the server can settle
/// on one database by itself.
const _loginForm =
    '<form method="post"><input type="hidden" name="csrf_token" '
    'value="token"/></form>';

const _odooText = 'The database manager has been disabled by the administrator';

/// One answer of the fake server.
class _Reply {
  const _Reply(this.status, [this.body = '', this.headers = const {}]);

  final int status;
  final String body;
  final Map<String, String> headers;
}

/// A fake Odoo server: `/web/database/list` answers [list], and `/web/login`
/// shows the sign-in form when [picksDatabase], else redirects to the
/// database selector. [onLoginPage] runs when the login page is asked for.
class _Server {
  _Server({required this.list, this.picksDatabase = false, this.onLoginPage});

  final String list;
  final bool picksDatabase;
  final void Function()? onLoginPage;

  _Reply answer(String method, Uri url) {
    if (url.path == '/web/database/list') return _Reply(200, list);
    if (url.path == '/web/login') {
      onLoginPage?.call();
      return picksDatabase
          ? const _Reply(200, _loginForm)
          : const _Reply(303, '', {'location': '/web/database/selector'});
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
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _Request(server.answer('POST', url));

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(server.answer(method, url));

  /// The rest is property setters and `close()`, none of which matter here.
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.reply);

  final _Reply reply;

  @override
  final HttpHeaders headers = _Headers(const {});

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() async => _Response(reply);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  _Headers(this.values);

  final Map<String, String> values;

  @override
  void forEach(void Function(String name, List<String> values) action) {
    values.forEach((name, value) => action(name, [value]));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.reply) : headers = _Headers(reply.headers);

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

  void serve(_Server server) => HttpOverrides.global = _Overrides(server);

  setUp(() {
    // Nothing remembered for any server unless a test says so.
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    previousOverrides = HttpOverrides.current;
  });

  tearDown(() => HttpOverrides.global = previousOverrides);

  group('LoginProvider on a server that hides its database list', () {
    Future<LoginProvider> lookUp(String url) async {
      final provider = LoginProvider();
      addTearDown(provider.dispose);
      provider.urlController.text = url;
      await provider.fetchDatabaseList();
      return provider;
    }

    test('that picks its own database: no choice, Next allowed', () async {
      serve(_Server(list: _accessDenied, picksDatabase: true));

      final provider = await lookUp('erp.example.com');

      expect(provider.serverPicksDatabase, isTrue);
      expect(provider.databaseSettled, isTrue);
      expect(provider.urlCheck, isTrue);
      expect(provider.database, isNull);
      expect(provider.dropdownItems, isEmpty);
      expect(provider.errorMessage, isNull);
    });

    test('with a database signed into before: that one is used', () async {
      serve(_Server(list: _accessDenied));
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );

      final provider = await lookUp('erp.example.com');

      expect(provider.database, 'main');
      expect(provider.databaseSettled, isTrue);
      expect(provider.serverPicksDatabase, isFalse);
      expect(provider.urlCheck, isTrue);
      expect(provider.dropdownItems, isEmpty);
      expect(provider.errorMessage, isNull);
    });

    test("with nothing to fall back on: Odoo's own words", () async {
      serve(_Server(list: _accessDenied));

      final provider = await lookUp('erp.example.com');

      expect(provider.errorMessage, _odooText);
      expect(provider.urlCheck, isFalse);
      expect(provider.database, isNull);
      expect(provider.serverPicksDatabase, isFalse);
      expect(provider.databaseSettled, isFalse);
    });

    test('an empty list with nothing to fall back on is still empty', () async {
      serve(_Server(list: '{"jsonrpc": "2.0", "id": 1, "result": []}'));

      final provider = await lookUp('erp.example.com');

      expect(provider.errorMessage, 'No databases found on this server.');
      expect(provider.urlCheck, isFalse);
      expect(provider.databaseSettled, isFalse);
    });

    test('a listing server still offers its list', () async {
      serve(
        _Server(
          list: '{"jsonrpc": "2.0", "id": 1, "result": ["b", "a"]}',
          picksDatabase: true,
        ),
      );

      final provider = await lookUp('erp.example.com');

      expect(provider.dropdownItems, ['a', 'b']);
      expect(provider.database, 'a');
      expect(provider.databaseSettled, isFalse);
      expect(provider.serverPicksDatabase, isFalse);
    });

    test('an answer for an address edited since is dropped', () async {
      final provider = LoginProvider();
      addTearDown(provider.dispose);
      serve(
        _Server(
          list: _accessDenied,
          picksDatabase: true,
          onLoginPage: () {
            // What the address field does on every edit.
            provider.urlController.text = 'other.example.com';
            provider.clearSettledDatabase();
          },
        ),
      );
      provider.urlController.text = 'erp.example.com';

      await provider.fetchDatabaseList();

      expect(provider.serverPicksDatabase, isFalse);
      expect(provider.databaseSettled, isFalse);
      expect(provider.urlCheck, isFalse);
      expect(provider.errorMessage, isNull);
    });

    test('editing the address drops the settled database', () async {
      serve(_Server(list: _accessDenied, picksDatabase: true));
      final provider = await lookUp('erp.example.com');

      provider.urlController.text = 'erp2.example.com';
      provider.clearSettledDatabase();

      expect(provider.serverPicksDatabase, isFalse);
      expect(provider.databaseSettled, isFalse);
      expect(provider.urlCheck, isFalse);
    });
  });

  group('Server step on a server that hides its database list', () {
    Future<void> enterServer(WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: ServerSetupScreen()));
      await tester.pump();
      await tester.enterText(find.byType(TextFormField), 'erp.example.com');
      // The lookup waits for typing to pause.
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
    }

    VoidCallback? nextButton(WidgetTester tester) =>
        tester.widget<LoginButton>(find.byType(LoginButton)).onPressed;

    double databaseFieldOpacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byType(LoginDropdownField),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;

    testWidgets('that picks its own database: no field, Next enabled', (
      tester,
    ) async {
      serve(_Server(list: _accessDenied, picksDatabase: true));

      await enterServer(tester);

      expect(databaseFieldOpacity(tester), 0);
      expect(find.byType(TextFormField), findsOneWidget);
      expect(find.text(_odooText), findsNothing);
      expect(nextButton(tester), isNotNull);
    });

    testWidgets('with a database signed into before: no field, Next enabled', (
      tester,
    ) async {
      serve(_Server(list: _accessDenied));
      await OdooServerDatabase.rememberDatabase(
        'https://erp.example.com',
        'main',
      );

      await enterServer(tester);

      expect(databaseFieldOpacity(tester), 0);
      expect(find.byType(TextFormField), findsOneWidget);
      expect(find.text(_odooText), findsNothing);
      expect(nextButton(tester), isNotNull);
    });

    testWidgets("with nothing to fall back on: Odoo's words, Next disabled", (
      tester,
    ) async {
      serve(_Server(list: _accessDenied));

      await enterServer(tester);

      expect(find.text(_odooText), findsOneWidget);
      expect(databaseFieldOpacity(tester), 0);
      // The server address is the only text field: no typed-in database.
      expect(find.byType(TextFormField), findsOneWidget);
      expect(nextButton(tester), isNull);
    });
  });
}
