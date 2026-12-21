import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'core/const/keys/global_keys.dart';
import 'core/providers/logout_view_model.dart';
import 'core/routing/page_transition.dart';
import 'core/services/device_user_agent.dart';
import 'core/services/odoo_session_manager.dart';
import 'core/services/session_service.dart';
import 'features/login/pages/server_setup_screen.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_provider.dart';
import 'features/company/providers/company_provider.dart';
import 'features/login/providers/login_provider.dart';
import 'features/profile/providers/profile_provider.dart';
import 'features/tasks/model/task_view_mode.dart';
import 'features/tasks/provider/task_provider.dart';
import 'features/shifts/provider/shift_list_provider.dart';
import 'features/employee/provider/employee_provider.dart';
import 'features/map/provider/map_provider.dart';
import 'features/dashboard/provider/timesheet_provider.dart';
import 'features/dashboard/provider/check_in_provider.dart';
import 'features/dashboard/provider/dashboard_task_provider.dart';
import 'features/dashboard/provider/task_stats_provider.dart';
import 'core/services/timer_notification_service.dart';
import 'features/review/services/review_service.dart';
import 'features/settings/providers/settings_provider.dart';
import 'features/splash/splash_screen.dart';
import 'features/timesheet/provider/timesheet_list_provider.dart';
import 'shared/widgets/connectivity_listener_widget.dart';


/// Route observer registered on the app's navigator so screens can react to
/// being covered or revealed (via `RouteAware`).
final RouteObserver<ModalRoute<void>> routeObserver =
RouteObserver<ModalRoute<void>>();
/// App entry point.
///
/// Initialises the Flutter binding and the running-timer notification service,
/// then runs the app inside a [MultiProvider] that exposes all global state
/// (timesheets, tasks, shifts, settings, theme, profile, company, login and
/// session). Task and dashboard providers start loading as soon as they are
/// created.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Before the first request, so Odoo's Devices list names this phone.
  await DeviceUserAgent.init();
  // Running-timer notification (no-op off Android).
  TimerNotificationService.instance.init();

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => TimesheetProvider()),
      ChangeNotifierProvider(create: (_) => CheckInProvider()),
      ChangeNotifierProvider(create: (_) => TaskStatsProvider()),
      // Kanban is Odoo's own default view for Field Service tasks.
      ChangeNotifierProvider(
        create: (_) =>
            TaskProvider(initialViewMode: TaskViewMode.kanban)..init(),
      ),
      ChangeNotifierProvider(create: (_) => DashboardTaskProvider()..init()),
      // Odoo 20 Shifts list (loaded only when that tab is shown).
      ChangeNotifierProvider(create: (_) => ShiftListProvider()),
      ChangeNotifierProvider(create: (_) => SettingsProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => ProfileProvider()),
      ChangeNotifierProvider(create: (_) => LogoutViewModel()),
      ChangeNotifierProvider(create: (_) => AssigneeProvider()),
      ChangeNotifierProvider(create: (_) => MapProvider()),

      ChangeNotifierProvider(create: (_) => TimesheetListProvider()),
      ChangeNotifierProvider<LoginProvider>(
        create: (_) => LoginProvider(),
      ),
      ChangeNotifierProvider<SessionService>.value(
        value: SessionService.instance,
      ),

      // Provide CompanyProvider globally and initialize companies on app start
      ChangeNotifierProvider(
        create: (_) {
          final p = CompanyProvider();
          // Kick off initial load from server; will show loading in selector
          p.initialize();
          return p;
        },
      ),

    ],
      child: const MyApp())
  );
}

/// Root widget: a [MaterialApp] with the Mobo light / dark themes, the global
/// navigator and messenger keys, and the splash screen as home.
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

/// State for [MyApp]; records an app open for the review prompt.
class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  /// Set when the app goes to the background, for the check on return.
  bool _wasBackgrounded = false;

  /// This widget is the root of your application.


  /// Schedules, shortly after the first frame, a record of this app open for the
  /// review prompt.
  @override
  void initState() {
    super.initState();
    // The server ended the session (Odoo's Preferences → Devices → Log out,
    // a password change, its db_name changed), so the account is signed out:
    // back to sign-in, saying why.
    OdooSessionManager.onSessionRejected = (message) {
      final context = navigatorKey.currentContext;
      if (context == null) return;
      // What the Logout button leaves behind: no timer runs on for an
      // account that is gone.
      LogoutViewModel.resetAccountState(context);
      navigatorKey.currentState?.pushAndRemoveUntil(
        dynamicRoute(context, ServerSetupScreen(initialErrorMessage: message)),
        (route) => false,
      );
    };
    WidgetsBinding.instance.addObserver(this);
    // Track app open for review system after a delay to ensure activity is ready
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(seconds: 2), () {
        ReviewService().trackAppOpen();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    OdooSessionManager.onSessionRejected = null;
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _wasBackgrounded = true;
    if (state == AppLifecycleState.resumed && _wasBackgrounded) {
      _wasBackgrounded = false;
      // The session may have been ended in Odoo while the app was away
      // (Preferences → Devices → Log out): land on sign-in now rather than
      // at the next failed call.
      unawaited(OdooSessionManager.verifySession());
    }
  }

  /// Builds the themed [MaterialApp], rebuilt when the theme mode changes and
  /// wrapped so connectivity changes are surfaced. Taps outside a text field
  /// dismiss the keyboard on every screen.
  @override
  Widget build(BuildContext context) {

    return Consumer<ThemeProvider>(

      builder: (context, provider, child) {
        return ConnectivityListenerWidget(
          child: MaterialApp(
            navigatorKey: navigatorKey,
            navigatorObservers: [routeObserver],
            scaffoldMessengerKey: scaffoldMessengerKey,
          title: 'Mobo Field Service',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: provider.themeMode,
          debugShowCheckedModeBanner: false,
          // Dismiss the keyboard when tapping outside a focused text field,
          // on every screen, without needing a per-screen GestureDetector.
          builder: (context, child) => GestureDetector(
            onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
            behavior: HitTestBehavior.opaque,
            child: child,
          ),
          home: SplashScreen()
          ),
        );
      }
    );
  }
}


