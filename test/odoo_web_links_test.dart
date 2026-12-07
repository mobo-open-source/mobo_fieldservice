import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/settings/pages/odoo_web_screen.dart';

void main() {
  test('Odoo 17 opens the record itself, not the Companies list', () {
    expect(
      OdooWebLinks.company('https://x.com/', '17.0', companyId: 3),
      'https://x.com/web#model=res.company&id=3&view_type=form',
    );
    expect(
      OdooWebLinks.myAccount('https://x.com', '17.0-20240101', userId: 7),
      'https://x.com/web#model=res.users&id=7&view_type=form',
    );
  });

  test('Odoo 18 and newer use path URLs', () {
    expect(
      OdooWebLinks.company('https://x.com', '18.0', companyId: 3),
      'https://x.com/odoo/res.company/3',
    );
    expect(
      OdooWebLinks.myAccount('https://x.com', '19.0', userId: 2),
      'https://x.com/odoo/res.users/2',
    );
  });
}
