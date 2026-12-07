import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/reset_password_service.dart';

void main() {
  test('reads the Odoo 20 reset result box', () {
    final ok = ResetPasswordService.alertForTest(
      '<div><p class="alert alert-success" role="status">\n Password reset instructions sent to your email address.\n</p></div>',
    );
    expect(ok?.success, isTrue);
    expect(ok?.text, 'Password reset instructions sent to your email address.');

    final bad = ResetPasswordService.alertForTest(
      '<p class="alert alert-danger" role="alert"> No account found for this login </p>',
    );
    expect(bad?.success, isFalse);
    expect(bad?.text, 'No account found for this login');

    expect(ResetPasswordService.alertForTest('<p>nothing</p>'), isNull);
  });
}
