import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/features/company/providers/company_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('with no session the provider starts empty and does not crash', () async {
    SharedPreferences.setMockInitialValues({});
    final p = CompanyProvider();
    expect(p.companies, isEmpty);
    expect(p.selectedCompanyId, isNull);
  });
}
