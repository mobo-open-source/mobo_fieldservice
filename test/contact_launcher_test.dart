import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/shared/helper/contact_launcher.dart';

void main() {
  test('phone numbers are reduced to what a dialer understands', () {
    expect(ContactLauncher.cleanPhone('(603) 996-3829'), '6039963829');
    expect(ContactLauncher.cleanPhone('+971 200 123 4562'), '+9712001234562');
    expect(ContactLauncher.cleanPhone('  '), '');
    expect(ContactLauncher.cleanPhone('n/a'), '');
  });
}
