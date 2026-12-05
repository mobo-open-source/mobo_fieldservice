import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/shared/widgets/animations/animations.dart';

void main() {
  testWidgets('FadeSlideIn shows its child and settles', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: FadeSlideIn(child: Text('hello')))),
    );
    await tester.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
  });

  testWidgets('items past the first screenful are not animated', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FadeSlideIn(index: 20, child: Text('late'))),
      ),
    );
    // Visible immediately, and not wrapped in any fade.
    expect(find.text('late'), findsOneWidget);
    expect(find.byType(Opacity), findsNothing);
  });

  testWidgets('AnimatedCount counts up to the value', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: AnimatedCount(value: 12))),
    );
    expect(find.text('0'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('SmoothSwitcher swaps states', (tester) async {
    Widget build(String k, String t) => MaterialApp(
      home: Scaffold(body: SmoothSwitcher(stateKey: k, child: Text(t))),
    );
    await tester.pumpWidget(build('a', 'first'));
    await tester.pumpWidget(build('b', 'second'));
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('second'), findsOneWidget);
  });

  testWidgets('PressableScale keeps the child tappable', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PressableScale(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox(width: 100, height: 100),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GestureDetector));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });
}
