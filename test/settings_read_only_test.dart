import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/features/settings/widgets/odoo_dropdown_tile.dart';

/// Language, Currency and Timezone in Settings are managed in Odoo: the app
/// shows them and cannot change them.
void main() {
  const currencies = [
    {'name': 'EUR', 'full_name': 'Euro'},
    {'name': 'USD', 'full_name': 'United States dollar'},
  ];

  Widget host(Widget tile) => MaterialApp(home: Scaffold(body: tile));

  testWidgets('read-only: the value as text, nothing to open', (tester) async {
    var changed = false;
    await tester.pumpWidget(
      host(
        OdooDropdownTile(
          readOnly: true,
          title: 'Currency',
          subtitle: 'Default currency for transactions',
          icon: HugeIcons.strokeRoundedDollar01,
          selectedValue: 'USD',
          options: currencies,
          isLoading: false,
          onChanged: (_) => changed = true,
          displayKey: 'full_name',
          valueKey: 'name',
        ),
      ),
    );

    // The readable name of the current value, not its code.
    expect(find.text('United States dollar'), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsNothing);
    expect(find.byIcon(Icons.arrow_drop_down), findsNothing);

    await tester.tap(find.text('United States dollar'));
    await tester.pumpAndSettle();
    expect(find.text('Euro'), findsNothing, reason: 'no list opens');
    expect(changed, isFalse);
  });

  testWidgets('read-only without options shows the value itself', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        OdooDropdownTile(
          readOnly: true,
          title: 'Language',
          subtitle: 'Select your preferred language',
          icon: HugeIcons.strokeRoundedTranslate,
          selectedValue: 'English',
          options: const [],
          isLoading: false,
          displayKey: 'name',
          valueKey: 'code',
        ),
      ),
    );
    expect(find.text('English'), findsOneWidget);
    expect(find.byType(DropdownButton<String>), findsNothing);
  });

  testWidgets('an editable tile is still a dropdown', (tester) async {
    String? picked;
    await tester.pumpWidget(
      host(
        OdooDropdownTile(
          title: 'Currency',
          subtitle: 'Default currency for transactions',
          icon: HugeIcons.strokeRoundedDollar01,
          selectedValue: 'USD',
          options: currencies,
          isLoading: false,
          onChanged: (v) => picked = v,
          displayKey: 'full_name',
          valueKey: 'name',
        ),
      ),
    );
    expect(find.byType(DropdownButton<String>), findsOneWidget);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Euro').last);
    await tester.pumpAndSettle();
    expect(picked, 'EUR');
  });
}
