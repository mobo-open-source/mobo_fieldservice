import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';

/// A widget whose `dispose()` throws — standing in for any real screen that
/// misbehaves while its route is being torn down.
class _ThrowsOnDispose extends StatefulWidget {
  const _ThrowsOnDispose();

  @override
  State<_ThrowsOnDispose> createState() => _ThrowsOnDisposeState();
}

class _ThrowsOnDisposeState extends State<_ThrowsOnDispose> {
  @override
  // ignore: must_call_super
  void dispose() {
    throw StateError('dispose failed');
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

Future<BuildContext> _pumpApp(WidgetTester tester) async {
  late BuildContext homeContext;
  await tester.pumpWidget(
    MaterialApp(
      scaffoldMessengerKey: GlobalKey<ScaffoldMessengerState>(),
      home: Builder(
        builder: (context) {
          homeContext = context;
          return const Scaffold(body: Text('home'));
        },
      ),
    ),
  );
  return homeContext;
}

void main() {
  setUp(CustomSnackbar.debugReset);

  testWidgets('shows a normal snackbar when nothing is wrong', (tester) async {
    final context = await _pumpApp(tester);

    CustomSnackbar.showError(context, 'Could not save');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.takeException(), isNull);
    expect(find.text('Could not save'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets(
    'still shows the message after a closed route failed to dispose',
    (tester) async {
      final context = await _pumpApp(tester);

      // Open a screen (with its own Scaffold) that throws when disposed, then
      // close it. Flutter abandons the rest of that teardown, which leaves the
      // route's Scaffold registered with the app's ScaffoldMessenger even
      // though it is no longer a live widget — after that every showSnackBar
      // used to throw "Looking up a deactivated widget's ancestor is unsafe".
      final navigator = Navigator.of(context);
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: _ThrowsOnDispose()),
        ),
      );
      await tester.pumpAndSettle();
      navigator.pop();
      await tester.pumpAndSettle();
      // The teardown error itself is expected here.
      expect(tester.takeException(), isA<StateError>());

      CustomSnackbar.showError(context, 'Could not save');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Finding out the messenger is broken costs one reported error (Flutter's
      // own, from the failed attempt) — and only one; the message still shows.
      expect(tester.takeException(), isA<FlutterError>());
      expect(find.text('Could not save'), findsOneWidget);

      // Later notices keep working and replace the previous one, without
      // touching the broken messenger (or reporting anything) again.
      CustomSnackbar.showSuccess(context, 'Saved');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text('Could not save'), findsNothing);

      // ...and go away on their own, like a snackbar would.
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Saved'), findsNothing);
    },
  );
}
