import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_feild_service/core/exceptions/non_json_response_exception.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

OdooClient _clientReplying(String body, {int status = 200}) => OdooClient(
  'http://odoo.test',
  httpClient: MockClient((http.Request _) async => http.Response(body, status)),
);

Future<Object> _errorFrom(OdooClient client) async {
  try {
    await client.callKw({
      'model': 'project.task',
      'method': 'search_read',
      'args': [[]],
      'kwargs': {},
    });
  } catch (e) {
    return e;
  }
  fail('call should have thrown');
}

void main() {
  group('NonJsonResponseException', () {
    test('recognises the FormatException odoo_rpc throws for an HTML page',
        () async {
      final e = await _errorFrom(
        _clientReplying(
          '<!DOCTYPE html>\n<html><head><title>502 Bad Gateway</title></head>'
          '<body>nginx</body></html>',
          status: 502,
        ),
      );

      // The exact failure shown in the app.
      expect(e, isA<FormatException>());
      expect(e.toString(), contains('<!DOCTYPE html>'));

      final wrapped = NonJsonResponseException.tryFrom(e);
      expect(wrapped, isNotNull);
      expect(wrapped!.pageTitle, '502 Bad Gateway');
      expect(wrapped.toString(), contains('502 Bad Gateway'));
      expect(wrapped.toString(), isNot(contains('FormatException')));
    });

    test('works when the page has no title', () async {
      final e = await _errorFrom(_clientReplying('<html><body>oops</body></html>'));
      final wrapped = NonJsonResponseException.tryFrom(e);
      expect(wrapped, isNotNull);
      expect(wrapped!.pageTitle, isNull);
      expect(wrapped.message, isNot(contains('null')));
    });

    test('does not swallow genuine Odoo errors', () async {
      final e = await _errorFrom(
        _clientReplying(
          '{"jsonrpc":"2.0","id":1,"error":{"code":200,'
          '"message":"Odoo Server Error","data":{"message":"boom"}}}',
        ),
      );
      expect(e, isA<OdooException>());
      expect(NonJsonResponseException.tryFrom(e), isNull);
    });

    test('ignores unrelated FormatExceptions', () {
      expect(
        NonJsonResponseException.tryFrom(const FormatException('bad int', '12x')),
        isNull,
      );
      expect(
        NonJsonResponseException.isHtmlDecodeError(StateError('x')),
        isFalse,
      );
    });
  });
}
