import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/utils/server_url_policy.dart';

void main() {
  group('ServerUrlPolicy', () {
    test('always allows https and scheme-less addresses', () {
      expect(ServerUrlPolicy.isAllowed('https://erp.example.com'), isTrue);
      expect(ServerUrlPolicy.isAllowed('https://8.8.8.8:8069'), isTrue);
      expect(ServerUrlPolicy.isAllowed('erp.example.com'), isTrue);
    });

    test('refuses plain http to public hosts', () {
      for (final url in [
        'http://erp.example.com',
        'http://odoo.test',
        'http://8.8.8.8:8069',
        'http://172.32.0.1',
        'http://100.128.0.1',
        'http://[2001:4860:4860::8888]',
        'http://[::ffff:8.8.8.8]',
      ]) {
        expect(ServerUrlPolicy.isAllowed(url), isFalse, reason: url);
        expect(ServerUrlPolicy.violation(url), ServerUrlPolicy.message);
        expect(
          () => ServerUrlPolicy.ensureAllowed(url),
          throwsA(isA<InsecureServerException>()),
        );
      }
    });

    test('allows plain http to local-network hosts', () {
      for (final url in [
        'http://localhost:8069',
        'http://127.0.0.1:8069',
        'http://10.0.20.75:8069',
        'http://172.16.5.4',
        'http://172.31.255.255',
        'http://192.168.1.10:8069',
        'http://169.254.10.1',
        'http://100.64.0.1',
        'http://[::1]:8069',
        'http://[fd12:3456::1]',
        'http://[fe80::1]',
        'http://[::ffff:192.168.1.10]',
        'http://odoo:8069',
        'http://odoo.local',
        'http://erp.office.lan',
        'http://erp.home.arpa',
        'http://erp.corp.internal',
      ]) {
        expect(ServerUrlPolicy.isAllowed(url), isTrue, reason: url);
        expect(() => ServerUrlPolicy.ensureAllowed(url), returnsNormally);
      }
    });

    test('refuses other schemes', () {
      expect(ServerUrlPolicy.isAllowed('ftp://192.168.1.10'), isFalse);
    });
  });
}
