import 'package:flutter/material.dart';

/// Global key of the root [Navigator], used to navigate or show dialogs without a
/// [BuildContext] (for example after a forced logout).
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
/// Global key of the root [ScaffoldMessenger], used to show snackbars from code that has
/// no [BuildContext].
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
