import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_feild_service/shared/widgets/avatars/initials_avatar.dart';
import 'package:mobo_feild_service/shared/widgets/avatars/profile_avatar.dart';
import 'package:shimmer/shimmer.dart';

// A valid 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('shimmers while loading', (tester) async {
    await tester.pumpWidget(
      _wrap(const ProfileAvatar(bytes: null, name: 'Ann Lee', isLoading: true)),
    );
    expect(find.byType(Shimmer), findsOneWidget);
    expect(find.byType(InitialsAvatar), findsNothing);
  });

  testWidgets('initials when there is no photo', (tester) async {
    await tester.pumpWidget(
      _wrap(const ProfileAvatar(bytes: null, name: 'Ann Lee')),
    );
    expect(find.byType(Shimmer), findsNothing);
    expect(find.byType(InitialsAvatar), findsOneWidget);
  });

  testWidgets('shimmer until the photo has decoded, then the image', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(ProfileAvatar(bytes: _png, name: 'Ann Lee', diameter: 48)),
    );
    expect(find.byType(Image), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(InitialsAvatar), findsNothing);
  });
}
