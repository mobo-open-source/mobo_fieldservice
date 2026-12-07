import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';
import 'package:mobo_feild_service/core/services/session_service.dart';
import 'package:mobo_feild_service/features/company/providers/company_provider.dart';
import 'package:mobo_feild_service/features/company/widgets/company_selector_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Company selection, as mobo_CRM handles it.
void main() {
  group('allowed_company_ids', () {
    test('puts the selected company first (Odoo: env.company)', () {
      expect(OdooSessionManager.allowedContext(3, [1, 3]), [3, 1]);
      expect(OdooSessionManager.allowedContext(3, [1, 2]), [3, 1, 2]);
      expect(OdooSessionManager.allowedContext(1, [1, 2]), [1, 2]);
      expect(OdooSessionManager.allowedContext(2, null), [2]);
    });
  });

  group('the company sheet', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<_FakeCompanies> open(
      WidgetTester tester, {
      VoidCallback? onChanged,
    }) async {
      final companies = _FakeCompanies();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CompanyProvider>.value(value: companies),
            ChangeNotifierProvider<SessionService>.value(
              value: SessionService.instance,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              appBar: AppBar(
                actions: [CompanySelectorWidget(onCompanyChanged: onChanged)],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('San Francisco'));
      await tester.pumpAndSettle();
      // The reload answers once the sheet is fully open.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      return companies;
    }

    testWidgets('follows the reload that opening it starts', (tester) async {
      final companies = await open(tester);
      expect(companies.reloads, 1, reason: 'opening reloads the list');
      expect(find.text('Chicago'), findsOneWidget,
          reason: 'a company the reload brought in shows up');
    });

    testWidgets('Reset discards the choice; nothing is switched',
        (tester) async {
      final companies = await open(tester);
      await tester.tap(find.text('Chicago'));
      await tester.pump();
      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('Reset'), findsNothing, reason: 'the sheet closed');
      expect(companies.switchedTo, isNull);
      expect(companies.selectedCompanyId, 1);
    });

    testWidgets('Confirm switches and tells the screen', (tester) async {
      var told = 0;
      final companies = await open(tester, onChanged: () => told++);
      await tester.tap(find.text('Chicago'));
      await tester.pump();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(companies.switchedTo, 3);
      expect(told, 1);
    });
  });
}

/// A company list that grows when it is reloaded (as the server's might).
class _FakeCompanies extends CompanyProvider {
  List<Map<String, dynamic>> _list = [
    {'id': 1, 'name': 'San Francisco'},
    {'id': 2, 'name': 'IN Company'},
  ];
  int _selected = 1;
  List<int> _allowed = [1];
  int reloads = 0;
  int? switchedTo;

  @override
  List<Map<String, dynamic>> get companies => _list;
  @override
  int? get selectedCompanyId => _selected;
  @override
  List<int> get selectedAllowedCompanyIds => _allowed;
  @override
  bool get isLoading => false;
  @override
  bool get isSwitching => false;
  @override
  String? get error => null;
  @override
  Map<String, dynamic>? get selectedCompany =>
      _list.firstWhere((c) => c['id'] == _selected);

  @override
  Future<void> initialize() async {
    reloads++;
    await Future<void>.delayed(const Duration(milliseconds: 800));
    _list = [..._list, {'id': 3, 'name': 'Chicago'}];
    notifyListeners();
  }

  @override
  Future<bool> switchCompany(int companyId) async {
    switchedTo = companyId;
    _selected = companyId;
    _allowed = {..._allowed, companyId}.toList();
    notifyListeners();
    return true;
  }

  @override
  Future<void> setAllowedCompanies(List<int> allowedIds) async {
    _allowed = allowedIds;
    notifyListeners();
  }
}
