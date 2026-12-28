import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/review/services/review_service.dart';
import '../shared/widgets/loaders/loading_indicator.dart';
import '../shared/widgets/dialogs/required_module_missing_dialog.dart';
import '../shared/widgets/dialogs/access_denied_dialog.dart';

import '../features/login/pages/server_setup_screen.dart';
import '../features/login/pages/app_lock_screen.dart';
import '../features/login/pages/get_started_screen.dart';

import '../core/exceptions/app_exceptions.dart';
import '../core/services/session_service.dart';
import '../core/services/module_probe.dart';
import '../core/services/odoo_session_manager.dart';
import '../core/services/biometric_context_service.dart';
import '../core/services/biometric_service.dart';
import '../core/services/connectivity_service.dart';
import '../core/services/database_expiry_service.dart';
import '../core/routing/page_transition.dart';
import '../core/utils/server_url_policy.dart';

import 'home_scaffold.dart';

/// Entry widget that decides which screen the app opens on.
///
/// It restores the saved session, validates it against the server and then routes
/// to the biometric lock, Server Setup, onboarding or the home scaffold.
class AppEntry extends StatefulWidget {
  /// Whether to bypass the biometric lock screen, set when re-entering the app
  /// right after a successful unlock.
  final bool skipBiometric;

  const AppEntry({super.key, this.skipBiometric = false});

  @override
  State<AppEntry> createState() => _AppEntryState();
}

/// State for [AppEntry]; runs the startup auth check once and picks the screen to show.
class _AppEntryState extends State<AppEntry> {
  /// Result of [_checkAuthStatus], computed once so rebuilds do not repeat the checks.
  late Future<Map<String, dynamic>> _initFuture;
  /// Guards against showing the missing-module dialog more than once across rebuilds.
  bool _moduleDialogShown = false;
  /// Guards against showing the access-denied dialog more than once across rebuilds.
  bool _accessDeniedDialogShown = false;

  /// Starts connectivity monitoring and begins the startup auth check.
  @override
  void initState() {
    super.initState();
    ConnectivityService.instance.startMonitoring();
    _initFuture = _checkAuthStatus();
  }

  ///checking auth status of user
  Future<Map<String, dynamic>> _checkAuthStatus() async {
    await SessionService.instance.initialize();
    final prefs = await SharedPreferences.getInstance();

    final session = SessionService.instance.currentSession;
    final isLoggedIn = session != null;
    var biometricEnabled = await BiometricService.isBiometricEnabled();
    // App Lock relies on the device's own screen lock / biometrics. If those
    // were removed after it was turned on, the lock could never be passed, so
    // switch it off instead of locking the user out of the app.
    if (biometricEnabled && !await BiometricService.isBiometricAvailable()) {
      await BiometricService.setBiometricEnabled(false);
      biometricEnabled = false;
    }

    // Onboarding is for a first launch only: someone already signed in
    // (e.g. updating from a version without it) counts as having seen it,
    // so logging out later goes straight to Server Setup.
    var hasSeenGetStarted = prefs.getBool(GetStartedScreen.seenKey) ?? false;
    if (isLoggedIn && !hasSeenGetStarted) {
      hasSeenGetStarted = true;
      await prefs.setBool(GetStartedScreen.seenKey, true);
    }

    bool sessionValid = false;
    bool fieldServiceInstalled = false;
    bool forceServerSetup = false;
    String? accessDeniedMessage;
    String? moduleMissingMessage;
    String? databaseExpiredMessage;

    // A session saved for a public server over plain HTTP (allowed by older
    // versions) would keep sending its session cookie unencrypted: end it
    // and ask the user to sign in again with the https:// address.
    if (isLoggedIn && !ServerUrlPolicy.isAllowed(session.serverUrl)) {
      await SessionService.instance.logout();
      databaseExpiredMessage = ServerUrlPolicy.message;
    } else if (isLoggedIn) {
      sessionValid = await OdooSessionManager.isSessionValid();

      if (sessionValid) {
        try {
          await OdooSessionManager.getClientEnsured();

          // The session sanity check and the module check are both
          // independent reads — firing them together instead of one
          // after another cuts a full round trip off every cold start.
          // If either fails, `Future.wait` reports that failure the same
          // way an awaited call would, so the catch below still works
          // the same.
          final results = await Future.wait([
            // Through the session manager: a session ended in Odoo since the
            // last start signs out to sign-in, saying why.
            OdooSessionManager.safeCallRPC(
              '/web/session/get_session_info',
              'call',
              {},
            ),
            // For every user, not only administrators: Odoo shows the
            // module list to administrators only (see ModuleProbe).
            ModuleProbe.installed(const [
              'industry_fsm',
              'hr_attendance',
              'planning_field_service',
            ], call: OdooSessionManager.safeCallKwWithoutCompany),
          ]);

          // Field Service & HR Attendance modules check
          // Which of the Field Service modules are installed. Odoo 17-19
          // need `industry_fsm` (tasks) + `hr_attendance` (check-in). Odoo 20
          // has no `industry_fsm`: Field Service is the Planning-based
          // `planning_field_service`, and attendance is optional (the
          // check-in card is simply hidden without it).
          final names = results[1] as Set<String>;

          final hasTaskFsm = names.contains('industry_fsm');
          final hasPlanningFsm =
              !hasTaskFsm && names.contains('planning_field_service');
          fieldServiceInstalled =
              (hasTaskFsm && names.contains('hr_attendance')) || hasPlanningFsm;

          if (!fieldServiceInstalled) {
            final missing = <String>[
              if (!hasTaskFsm)
                '"Field Service" — industry_fsm (Odoo 17 to 19) or '
                    'planning_field_service (Odoo 20)',
              if (!names.contains('hr_attendance'))
                '"Attendances" — hr_attendance',
            ];
            moduleMissingMessage =
                'The required module${missing.length > 1 ? 's are' : ' is'} '
                'not installed on the server:\n\n'
                '${missing.map((m) => '• $m').join('\n')}\n\n'
                'Please ask your administrator to install '
                '${missing.length > 1 ? 'them' : 'it'}.';
          }

          if (fieldServiceInstalled) {
            final sessionService = SessionService.instance;
            final currentSession = await OdooSessionManager.getCurrentSession();

            // Caching the account's profile (its own RPC round trip),
            // the database-expiry backstop, and the group/portal-access
            // backstop are all independent of each other and of each
            // other's results -- fired together rather than one after
            // another, since the common case is all three come back
            // clean and this was pure sequential wait for nothing.
            // Expiry still wins if somehow more than one reports a
            // problem, matching the priority the old sequential version
            // gave it (it never even ran the access check once expired).
            final checks = await Future.wait([
              if (currentSession != null)
                sessionService
                    .storeAccount(
                      currentSession,
                      currentSession.password,
                      markAsCurrent: true,
                    )
                    .then((_) => null)
              else
                Future.value(null),
              DatabaseExpiryService.isExpired(),
              OdooSessionManager.checkCurrentSessionAccess(),
            ]);
            final expired = checks[1] as bool;
            final deniedMessage = checks[2] as String?;

            if (expired) {
              databaseExpiredMessage = DatabaseExpiredException.message;
              await OdooSessionManager.logout();
            } else if (deniedMessage != null) {
              accessDeniedMessage = deniedMessage;
              await OdooSessionManager.logout();
            }
          }
        } catch (e) {
          // Only a session Odoo itself ended (the session manager checks, and
          // throws an AuthException) should kick the user
          // back to Server Setup here. Previously *any* exception from this
          // sanity check — a DNS blip, a request timeout, a transient 5xx —
          // was treated identically to a real auth failure, which is why
          // the app appeared to "auto logout" on ordinary network hiccups
          // (very common right after a cold start, when this check runs).
          if (e is AuthException) {
            forceServerSetup = true;
          } else {
            // Network/transient error — we can't confirm the module check,
            // but there's no reason to assume it changed since the last
            // successful check either. Let the user stay logged in instead
            // of forcing them out for something that isn't their fault.
            fieldServiceInstalled = true;
          }
        }
      }
    }

    return {
      // A denied/expired account was already logged out above, so it must
      // not be treated as logged-in from here on — otherwise the
      // biometric/module checks below would still evaluate against a
      // session that no longer exists.
      'isLoggedIn': isLoggedIn &&
          sessionValid &&
          accessDeniedMessage == null &&
          databaseExpiredMessage == null,
      'biometricEnabled': biometricEnabled,
      'hasSeenGetStarted': hasSeenGetStarted,
      'fieldServiceInstalled': fieldServiceInstalled,
      'forceServerSetup': forceServerSetup,
      'accessDeniedMessage': accessDeniedMessage,
      'moduleMissingMessage': moduleMissingMessage,
      'databaseExpiredMessage': databaseExpiredMessage,
    };
  }

  /// Shows a loader while the startup check runs, then returns the screen that matches
  /// its outcome (Server Setup, lock screen, onboarding or [HomeScaffold]).
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _initFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: LoadingIndicator()));
        }

        if (snapshot.hasError || snapshot.data == null) {
          return const ServerSetupScreen();
        }

        final data = snapshot.data!;
        final isLoggedIn = data['isLoggedIn'] as bool;
        final biometricEnabled = data['biometricEnabled'] as bool;
        final fieldServiceInstalled = data['fieldServiceInstalled'] as bool;
        final forceServerSetup = data['forceServerSetup'] as bool;
        final accessDeniedMessage = data['accessDeniedMessage'] as String?;
        final moduleMissingMessage = data['moduleMissingMessage'] as String?;
        final databaseExpiredMessage =
            data['databaseExpiredMessage'] as String?;

        // The restored session's database turned out to have expired —
        // already logged out inside _checkAuthStatus, so just explain why
        // and land on Server Setup instead of ever building HomeScaffold.
        // Shown the same way every other Server Setup error is (inline,
        // under the fields), not as a one-off snackbar.
        if (databaseExpiredMessage != null) {
          return ServerSetupScreen(initialErrorMessage: databaseExpiredMessage);
        }

        // The restored session turned out to belong to a portal user (or
        // otherwise lacks the required access) — already logged out inside
        // _checkAuthStatus, so just explain why and land on Server Setup
        // instead of ever building HomeScaffold for it.
        if (accessDeniedMessage != null) {
          if (!_accessDeniedDialogShown) {
            _accessDeniedDialogShown = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) showAccessDeniedDialog(context, accessDeniedMessage);
            });
          }
          return const ServerSetupScreen();
        }

        if (forceServerSetup) {
          return const ServerSetupScreen();
        }

        final biometricContext = BiometricContextService();
        final shouldSkipBiometric =
            widget.skipBiometric || biometricContext.shouldSkipBiometric;

        //  Biometric gate
        if (isLoggedIn &&
            biometricEnabled &&
            !shouldSkipBiometric &&
            fieldServiceInstalled) {
          return AppLockScreen(
            onAuthenticationSuccess: () {
              Navigator.pushReplacement(
                context,
                dynamicRoute(context, const AppEntry(skipBiometric: true)),
              );
            },
          );
        }

        // Field Service module missing → show popup then go to login
        if (isLoggedIn && !fieldServiceInstalled) {
          if (!_moduleDialogShown) {
            _moduleDialogShown = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              showDialog(
                context: context,
                barrierDismissible: false,
                builder: (_) => RequiredModuleMissingDialog(
                  message:
                      moduleMissingMessage ??
                      'The required modules are not installed on the server:\n\n'
                          '• "Field Service" — industry_fsm (Odoo 17 to 19) or '
                          'planning_field_service (Odoo 20)\n'
                          '• "Attendances" — hr_attendance\n\n'
                          'Please ask your administrator to install them.',
                ),
              );
            });
          }
          return const ServerSetupScreen();
        }

        // Logged in → App
        if (isLoggedIn) {
          return const HomeScaffold();
        }

        //  Not logged in: onboarding on the very first launch, else
        //  straight to Server Setup.
        if (data['hasSeenGetStarted'] != true) {
          return const GetStartedScreen();
        }
        return const ServerSetupScreen();
      },
    );
  }
}
