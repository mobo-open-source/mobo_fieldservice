import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_feild_service/core/models/appsession.dart';
import 'package:mobo_feild_service/core/services/device_user_agent.dart';
import 'package:mobo_feild_service/core/services/odoo_http_client.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

void main() {
  group('DeviceUserAgent.build', () {
    test('the moto g45 5G reads as the app, then the phone', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '15',
        model: 'Motorola moto g45 5G',
        appVersion: '1.0.0',
      );
      expect(
        ua,
        'MoboFieldService/1.0.0 (Linux; Android 15; Motorola moto g45 5G) '
        'Mozilla/5.0',
      );
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('Android: app name, then the device; Odoo reads "Android Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '14',
        model: 'Google Pixel 7',
        appVersion: '2.0.1',
      );
      expect(
        ua,
        'MoboFieldService/2.0.1 (Linux; Android 14; Google Pixel 7) Mozilla/5.0',
      );
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('iPhone: Odoo reads "Iphone Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.iphone,
        osVersion: '17.5',
        model: 'iPhone 15 Pro',
        appVersion: '2.0.1',
      );
      expect(ua, contains('iPhone 15 Pro'));
      expect(DeviceUserAgent.odooReads(ua), ('iphone', 'mozilla'));
    });

    test('iPad: Odoo reads "Ipad Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.ipad,
        osVersion: '17.5',
        model: 'iPad Air',
      );
      expect(ua, contains('iPad Air'));
      expect(DeviceUserAgent.odooReads(ua), ('ipad', 'mozilla'));
    });

    test('a model Odoo would read as a browser is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '14',
        model: 'Motorola Edge 40',
        appVersion: '2.0.1',
      );
      expect(ua, isNot(contains('Edge')));
      expect(ua, contains('Android 14'));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('a model Odoo would read as another platform is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Studios Phone',
      );
      expect(ua, isNot(contains('Studios')));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('characters that could break the header are removed', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Pixel (7);\r\nX-Evil: 1',
      );
      expect(ua, isNot(contains('\n')));
      expect(ua, isNot(contains(':')));
      expect('('.allMatches(ua).length, 1);
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });
  });

  group('DeviceUserAgent.odooReads matches Odoo on real browsers', () {
    test('Chrome on Linux', () {
      expect(
        DeviceUserAgent.odooReads(
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
        ),
        ('linux', 'chrome'),
      );
    });

    test("Dart's default client is unknown to Odoo", () {
      expect(DeviceUserAgent.odooReads('Dart/3.11 (dart:io)'), (null, null));
    });
  });

  test('every Odoo request carries the device user agent', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    String? seen;
    server.listen((request) {
      seen = request.headers.value(HttpHeaders.userAgentHeader);
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write('{"jsonrpc": "2.0", "id": 1, "result": {}}')
        ..close();
    });
    final url = 'http://127.0.0.1:${server.port}';
    final client = OdooClient(url, httpClient: OdooHttpClient());
    try {
      await client.callRPC('/web/session/get_session_info', 'call', {});
    } finally {
      client.close();
      await server.close(force: true);
    }
    expect(seen, DeviceUserAgent.value);
    expect(seen, startsWith('MoboFieldService'));
  });

  test('a user agent set on the request is replaced, not doubled', () async {
    String? seen;
    final client = OdooHttpClient(
      MockClient((request) async {
        seen = request.headers['user-agent'];
        return http.Response('', 200);
      }),
    );
    await client.get(
      Uri.parse('https://odoo.example.com/web/x'),
      headers: {'user-agent': 'Dart/3.11 (dart:io)'},
    );
    expect(seen, DeviceUserAgent.value);
  });

  group('the session manager sends the device user agent', () {
    final seen = <String, String?>{};

    /// Answers every request as Odoo would for user 2, noting its user agent.
    MockClient odoo() => MockClient((request) async {
      seen[request.url.path] = request.headers['User-Agent'];
      return http.Response(
        '{"jsonrpc": "2.0", "id": 1, "result": {"uid": 2}}',
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    setUp(seen.clear);

    test('when it ends a session on the server', () async {
      await http.runWithClient(
        () => OdooSessionManager.endServerSession(
          serverUrl: 'https://odoo.example.com',
          sessionId: 'sid',
        ),
        odoo,
      );
      expect(seen, {'/web/session/destroy': DeviceUserAgent.value});
    });

    test('when it asks the server whether a session still holds', () async {
      final session = AppSessionData(
        odooSession: OdooSession(
          id: 'sid',
          userId: 2,
          partnerId: 3,
          companyId: 1,
          allowedCompanies: const [],
          userLogin: 'admin',
          userName: 'Administrator',
          userLang: 'en_US',
          userTz: 'UTC',
          isSystem: true,
          dbName: 'prod',
          serverVersion: '18',
        ),
        password: '',
        serverUrl: 'https://odoo.example.com',
        database: 'prod',
      );
      await http.runWithClient(
        () => OdooSessionManager.renewSession(
          OdooClient(
            'https://odoo.example.com',
            sessionId: session.odooSession,
          ),
          session,
        ),
        odoo,
      );
      expect(seen, {'/web/session/get_session_info': DeviceUserAgent.value});
    });
  });
}
