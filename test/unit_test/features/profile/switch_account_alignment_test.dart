import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import 'package:mobo_feild_service/core/services/session_service.dart';
import 'package:mobo_feild_service/core/theme/app_theme.dart';
import 'package:mobo_feild_service/features/profile/widgets/switch_account_widget.dart';

/// Regression test for the "chevron icons don't line up" report: the
/// Settings row (a plain ListTile) and the Switch Accounts row (an
/// ExpansionTile) sit in the same card, and their trailing arrows must land
/// on the same horizontal line for the card to look intentional.
void main() {
  testWidgets(
    'Settings chevron and Switch Accounts chevron are vertically centered '
    'on the same line',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: ChangeNotifierProvider<SessionService>.value(
            value: SessionService(),
            child: Scaffold(
              body: Column(
                children: [
                  // Mirrors profile_screen.dart's Settings ListTile exactly.
                  Container(
                    key: const Key('settings_row'),
                    child: ListTile(
                      leading: const HugeIcon(
                        icon: HugeIcons.strokeRoundedSettings02,
                        size: 22,
                        color: Colors.black87,
                      ),
                      title: const Text(
                        'Settings',
                        style: TextStyle(
                          fontWeight: FontWeight.normal,
                          fontSize: 16,
                        ),
                      ),
                      subtitle: const Text('App preferences and sync options'),
                      trailing: const Icon(
                        Icons.chevron_right_rounded,
                        key: Key('settings_chevron'),
                      ),
                      onTap: () {},
                    ),
                  ),
                  Container(
                    key: const Key('switch_row'),
                    child: const SwitchAccountWidget(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Compare each chevron's vertical offset *within its own row* --
      // the two rows sit at different absolute Y positions in the Column,
      // so only the relative (row-local) offset is meaningful here.
      final settingsRowTop = tester.getTopLeft(
        find.byKey(const Key('settings_row')),
      ).dy;
      final switchRowTop = tester.getTopLeft(
        find.byKey(const Key('switch_row')),
      ).dy;

      final settingsIconCenter = tester.getCenter(
        find.byKey(const Key('settings_chevron')),
      );
      final switchIconCenter = tester.getCenter(
        find.byIcon(Icons.keyboard_arrow_down_rounded),
      );

      final settingsOffset = settingsIconCenter.dy - settingsRowTop;
      final switchOffset = switchIconCenter.dy - switchRowTop;

      expect(
        switchOffset,
        closeTo(settingsOffset, 1.0),
        reason:
            'the Switch Accounts chevron should sit at the same relative '
            'height within its row as the Settings chevron does in its row '
            '(settings offset: $settingsOffset, switch offset: $switchOffset)',
      );
    },
  );
}
