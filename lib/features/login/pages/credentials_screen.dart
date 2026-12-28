
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import 'package:provider/provider.dart';
import '../../../shared/widgets/loaders/loading_widget.dart';
import '../../../app/app_entry.dart';
import '../../../core/routing/page_transition.dart';
import '../providers/login_provider.dart';
import 'otp_page.dart';
import 'reset_password_screen.dart';
import 'login_layout.dart';
import '../../../core/services/session_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/biometric_context_service.dart';
import '../../../core/services/database_expiry_service.dart';
import '../../../core/utils/server_url_utils.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../features/dashboard/provider/timesheet_provider.dart';
import '../../../features/dashboard/provider/dashboard_task_provider.dart';
import '../../../features/dashboard/provider/check_in_provider.dart';
import '../../../features/dashboard/provider/task_stats_provider.dart';
import '../../../features/tasks/provider/task_provider.dart';
import '../../../features/shifts/provider/shift_list_provider.dart';
import '../../../features/employee/provider/employee_provider.dart';
import '../../../features/timesheet/provider/timesheet_list_provider.dart';
import '../../../features/map/provider/map_provider.dart';
import '../../profile/providers/profile_provider.dart';

/// Outcome of [_CredentialsScreenState._addNewAccount], used to decide which feedback to show.
enum _AddAccountResult { success, accessDenied, twoFactor, failed }

/// Email / password sign-in screen shown after the server and database are chosen.
///
/// Used for the normal sign-in flow and, when [isAddingAccount] is true, for
/// adding an additional account to the device. Handles two-factor redirection,
/// access-denied dialogs and resetting feature providers after a successful login.
class CredentialsScreen extends StatefulWidget {
  /// Server URL chosen on the previous screen.
  final String url;
  /// Database name chosen on the previous screen.
  final String database;
  /// Whether the screen adds another account instead of performing the first sign-in.
  final bool isAddingAccount;
  /// Optional username to prefill; when set, focus starts on the password field.
  final String? prefilledUsername;

  /// The server hides its database list but picks its own database; [database]
  /// is empty and its name is learnt when signing in.
  final bool serverPicksDatabase;

  const CredentialsScreen({
    super.key,
    required this.url,
    required this.database,
    this.isAddingAccount = false,
    this.prefilledUsername,
    this.serverPicksDatabase = false,
  });

  @override
  State<CredentialsScreen> createState() => _CredentialsScreenState();
}

/// State for [CredentialsScreen]; owns a [LoginProvider] and the form validation flags.
class _CredentialsScreenState extends State<CredentialsScreen> {
  /// Login view-model created for this screen and disposed with it.
  late LoginProvider _provider;

  /// Control when to show validation messages
  bool _shouldValidate = false;

  /// Track field-level errors
  bool emailHasError = false;
  bool passwordHasError = false;

  /// General/inline error shown under fields
  String? inlineError;

  /// Focus management
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _passwordFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _provider = LoginProvider();

    // Set the URL and database from the previous screen
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _provider.urlController.text = widget.url;
      // The provider may already be looking up the last used server.
      _provider.clearSettledDatabase();
      _provider.setDatabase(widget.database);

      // Set prefilled username if provided
      if (widget.prefilledUsername != null &&
          widget.prefilledUsername!.isNotEmpty) {
        _provider.emailController.text = widget.prefilledUsername!;
      }

      // Smart autofocus: if email is empty, focus email; otherwise focus password
      if (mounted) {
        if (_provider.emailController.text.isEmpty) {
          FocusScope.of(context).requestFocus(_emailFocus);
        } else {
          FocusScope.of(context).requestFocus(_passwordFocus);
        }
      }
    });
  }

  /// Unified submit handler used by both the Sign In button and Enter key on password field
  Future<void> _handleSubmit(LoginProvider provider) async {

    FocusScope.of(context).unfocus();
    setState(() {
      _shouldValidate = true;
    });
    final formValid = provider.formKey.currentState?.validate() ?? false;
    setState(() {
      emailHasError = provider.emailController.text.isEmpty;
      final pwd = provider.passwordController.text;
      passwordHasError = pwd.isEmpty || pwd.isEmpty;
      inlineError = null;
    });

    if (!formValid) {
      await HapticFeedback.lightImpact();
      return;
    }

    // The server picks its own database: learn its name first, so everything
    // below signs in exactly as it does with a chosen one.
    if (widget.serverPicksDatabase) {
      final resolution = await provider.resolveServerDatabase();
      if (!mounted) return;
      if (resolution == ServerDatabaseResolution.twoFactorRequired) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TotpPage(
              protocol: provider.selectedProtocol,
              serverUrl: provider.urlController.text.trim(),
              database: '',
              username: provider.emailController.text.trim(),
              password: provider.passwordController.text.trim(),
              pendingSessionId: provider.pendingTwoFactorSessionId,
            ),
          ),
        );
        return;
      }
      if (resolution == ServerDatabaseResolution.failed) {
        await HapticFeedback.heavyImpact();
        if (!mounted) return;
        setState(() => inlineError = provider.errorMessage);
        return;
      }
    }

    if (widget.isAddingAccount) {
      final result = await _addNewAccount(provider);
      if (!mounted) return;
      switch (result) {
        case _AddAccountResult.success:
          setState(() => inlineError = null);
          break;
        case _AddAccountResult.accessDenied:
          // Dialog already shown inside _addNewAccount — clear any inline error
          setState(() => inlineError = null);
          break;
        case _AddAccountResult.twoFactor:
          // Navigation to TotpPage already handled inside _addNewAccount
          setState(() => inlineError = null);
          break;
        case _AddAccountResult.failed:
          await HapticFeedback.heavyImpact();
          if (!mounted) return;
          setState(() {
            inlineError = provider.errorMessage ?? 'Failed to add account';
          });
          break;
      }
    } else {
      final biometricContext = BiometricContextService();
      biometricContext.startAccountOperation('login');

      final ok = await provider.login(context);


      if (!mounted) return;


      switch(ok){
        case LoginResult.success:
          setState(() {
            inlineError = null;
          });

          await Future.delayed(const Duration(milliseconds: 100));
          // Save autofill data and finish autofill context
          TextInput.finishAutofillContext(shouldSave: true);

          if (mounted) {
            context.read<TimesheetProvider>().reset();
            context.read<DashboardTaskProvider>().reset();
            context.read<TaskProvider>().reset();
            context.read<ShiftListProvider>().reset();
            context.read<AssigneeProvider>().reset();
            context.read<TimesheetListProvider>().reset();
            context.read<TaskStatsProvider>().reset();
            context.read<CheckInProvider>().reset();
            context.read<MapProvider>().reset();
            context.read<ProfileProvider>().resetState();
          }

          Navigator.of(context).pushAndRemoveUntil(
            dynamicRoute(context, const AppEntry()),
            // dynamicRoute(context, const OtpPage()),
                (route) => false,
          );
          break;

        case LoginResult.twoFactorRequired:
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TotpPage(
                protocol: provider.selectedProtocol,
                serverUrl: provider.urlController.text.trim(),
                database: provider.database!,
                username: provider.emailController.text.trim(),
                password: provider.passwordController.text.trim(),
              ),
            ),
          );
          break;
        case LoginResult.invalidCredentials:
          setState(() => inlineError = 'Invalid username or password');
          break;

        case LoginResult.networkError:
          setState(() => inlineError = 'Network error');
          break;

        case LoginResult.databaseExpired:
          setState(() {
            inlineError = provider.errorMessage ?? DatabaseExpiredException.message;
          });
          break;

        case LoginResult.accessDenied:
          await HapticFeedback.heavyImpact();
          if (mounted) {
            showAccessDeniedDialog(
              context,
              provider.errorMessage ?? 'Access Denied',
            );
          }
          break;
      }

    }
  }

  @override
  void dispose() {
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _provider.dispose();
    super.dispose();
  }

  /// Signs in as an additional user and makes it the active account.
  ///
  /// Checks portal / Field Service access first, authenticates, persists the account
  /// in the stored-accounts list, remembers the server, resets all feature providers
  /// and restarts the app entry flow. A two-factor challenge opens the TOTP page.
  /// Returns an [_AddAccountResult]; failure messages are written to
  /// [LoginProvider.errorMessage].
  Future<_AddAccountResult> _addNewAccount(LoginProvider provider) async {
    final biometricContext = BiometricContextService();
    biometricContext.startAccountOperation('add_account');

    // Unlike `provider.login()` (the normal sign-in path, which manages
    // `isLoading` internally), this "add account" path never touched it at
    // all — the `LoginButton`'s spinner never showed for the whole
    // duration of the request. Mirror the same start/finally reset here.
    setState(() => provider.isLoading = true);

    try {
      final sessionService = SessionService.instance;
      final current = sessionService.currentSession;
      String serverUrl = widget.url.isNotEmpty
          ? widget.url
          : (current?.serverUrl ?? '');
      // On a server that picks its own database the name was resolved into
      // the provider; never fall back to the current account's there.
      final selectedDatabase = widget.serverPicksDatabase
          ? provider.database ?? ''
          : widget.database;
      String database = selectedDatabase.isNotEmpty
          ? selectedDatabase
          : (current?.database ?? '');

      serverUrl = _ensureScheme(serverUrl);

      if (serverUrl.isEmpty || database.isEmpty) {
        provider.errorMessage =
            'Server URL or Database is missing. Please go back and try again.';
        biometricContext.endAccountOperation('add_account');
        return _AddAccountResult.failed;
      }

      // On a server that picks its own database the account is already
      // signed in, by resolveServerDatabase: that session is the sign-in.
      final signedIn = await provider.takeServerDatabaseSession();

      // Check portal user and Field Service access BEFORE authenticate()
      // Uses an isolated client — never touches _cachedSession or SharedPreferences.
      final accessError = await OdooSessionManager.checkUserAccess(
        serverUrl: serverUrl,
        database: database,
        username: provider.emailController.text.trim(),
        password: provider.passwordController.text,
        signedInSession: signedIn,
      );
      if (accessError != null) {
        biometricContext.endAccountOperation('add_account');
        if (mounted) showAccessDeniedDialog(context, accessError);
        return _AddAccountResult.accessDenied;
      }

      // Access confirmed — create the real session
      final newSession = await OdooSessionManager.authenticate(
        serverUrl: serverUrl,
        database: database,
        username: provider.emailController.text.trim(),
        password: provider.passwordController.text,
        signedInSession: signedIn,
      );

      if (newSession == null) {
        provider.errorMessage =
            'Authentication failed. Please check your credentials.';
        biometricContext.endAccountOperation('add_account');
        return _AddAccountResult.failed;
      }

      final userCompanies = await OdooSessionManager.getAllowedCompaniesList();
      final selectedCompany = newSession.companyId;
      final fixedSession = newSession.copyWith(
        selectedCompanyId: selectedCompany,
        allowedCompanyIds: newSession.allowedCompanyIds,
      );
      await fixedSession.saveToPrefs();
      await OdooSessionManager.updateSession(fixedSession);
      sessionService.updateSession(fixedSession);

      // Persist this account as its own distinct entry in `storedAccounts`
      // right now, synchronously, while we know for certain we just
      // authenticated as THIS user -- don't rely on `AppEntry`'s later,
      // best-effort `storeAccount()` side effect (gated behind two more
      // RPCs, wrapped in a try/catch that silently no-ops on any
      // transient failure). Without this call, "Add Account" never wrote
      // a separate record at all: the Switch Accounts list kept showing
      // only the original account's own stored row, so "switching" to
      // what looked like the new account actually just re-authenticated
      // as the one that was already active.
      await sessionService.storeAccount(
        fixedSession,
        provider.passwordController.text,
        markAsCurrent: true,
      );

      try {
        final prefs = await SharedPreferences.getInstance();
        List<String> urls = prefs.getStringList('previous_server_urls') ?? [];
        if (!urls.contains(serverUrl)) {
          urls.insert(0, serverUrl);
          if (urls.length > 10) urls = urls.take(10).toList();
          await prefs.setStringList('previous_server_urls', urls);
        }
        await prefs.setString('server_db_$serverUrl', database);
      } catch (_) {}

      await sessionService.switchToAccount(fixedSession);

      if (mounted) {
        context.read<TimesheetProvider>().reset();
        context.read<DashboardTaskProvider>().reset();
        context.read<TaskProvider>().reset();
        context.read<ShiftListProvider>().reset();
        context.read<AssigneeProvider>().reset();
        context.read<TimesheetListProvider>().reset();
        context.read<TaskStatsProvider>().reset();
        context.read<CheckInProvider>().reset();
        context.read<MapProvider>().reset();
        context.read<ProfileProvider>().resetState();

        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(context, const AppEntry()),
          (route) => false,
        );
      }

      biometricContext.endAccountOperation('add_account');
      return _AddAccountResult.success;
    } catch (e) {
      biometricContext.endAccountOperation('add_account');

      // 2FA detected
      if (e is MfaRequiredException) {
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => TotpPage(
                protocol: provider.selectedProtocol,
                serverUrl: provider.urlController.text.trim(),
                database: provider.database!,
                username: provider.emailController.text.trim(),
                password: provider.passwordController.text.trim(),
              ),
            ),
          );
        }
        return _AddAccountResult.twoFactor;
      }

      final msg = e.toString().toLowerCase();

      // Wrong credentials
      if (msg.contains('access denied') ||
          msg.contains('wrong login') ||
          msg.contains('invalid login')) {
        provider.errorMessage = 'Invalid username or password. Please check your credentials.';
        return _AddAccountResult.failed;
      }

      // Network / other errors
      if (msg.contains('network') ||
          msg.contains('socket') ||
          msg.contains('timeout') ||
          msg.contains('unreachable')) {
        provider.errorMessage = 'Network error. Please check your connection and try again.';
        return _AddAccountResult.failed;
      }

      provider.errorMessage = 'Failed to add account. Please check your credentials and try again.';
      return _AddAccountResult.failed;
    } finally {
      if (mounted) setState(() => provider.isLoading = false);
    }
  }

  /// Ensures the URL has a scheme (http/https). Defaults to https if missing.
  String _ensureScheme(String url) => normalizeServerUrl(url);

  /// Builds the sign-in form with email, password, forgot-password link, inline error and submit button.
  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider.value(
      value: _provider,
      child: Consumer<LoginProvider>(
        builder: (context, provider, child) {
          // Sync inlineError with provider.errorMessage -- except for
          // module-missing/portal/access-denied conditions, which the
          // LoginResult.accessDenied case below already shows as a popup
          // via showAccessDeniedDialog. Mirroring those here too meant the
          // raw "Module Missing: ..." string also rendered as inline form
          // text underneath the password field at the same time the
          // dialog was shown.
          final providerError = provider.errorMessage;
          final suppressInline =
              providerError != null && isAccessDeniedMessage(providerError);
          final nextInlineError = suppressInline ? null : providerError;
          if (nextInlineError != inlineError) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              setState(() {
                inlineError = nextInlineError;
              });
            });
          }

          return LoginLayout(
            title: widget.isAddingAccount ? 'Add Account' : 'Sign In',
            subtitle: widget.isAddingAccount
                ? 'Enter credentials for the new account'
                : 'Enter your credentials to continue',
            backButton: Positioned(
              top: 24,
              left: 0,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  borderRadius: BorderRadius.circular(32),
                  child: Container(
                    height: 64,
                    width: 64,
                    alignment: Alignment.center,
                    child: const HugeIcon(
                      icon:HugeIcons.strokeRoundedArrowLeft01,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
            child: Form(
              key: provider.formKey,
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Email Field
                    LoginTextField(
                      autofillHints: const [
                        AutofillHints.username,
                        AutofillHints.email,
                      ],
                      controller: provider.emailController,
                      hint: 'Email',
                      prefixIcon: HugeIcon(icon: HugeIcons.strokeRoundedMail01, size: 20),
                      keyboardType: TextInputType.emailAddress,
                      enabled: !provider.disableFields,
                      focusNode: _emailFocus,
                      textInputAction: TextInputAction.next,
                      hasError: emailHasError,
                      autovalidateMode: _shouldValidate
                          ? AutovalidateMode.onUserInteraction
                          : AutovalidateMode.disabled,
                      validator: (value) {
                        if (provider.isLoadingDatabases || !_shouldValidate) {
                          return null;
                        }
                        if (value == null || value.isEmpty) {
                          return 'Email is required';
                        }
                        return null;
                      },
                      onChanged: (val) {
                        setState(() {
                          emailHasError = val.isEmpty;
                          if (inlineError != null) {
                            inlineError = null;
                          }
                        });
                      },
                      onFieldSubmitted: (_) {
                        FocusScope.of(context).requestFocus(_passwordFocus);
                      },
                    ),
                    const SizedBox(height: 16),

                    // Password Field
                    LoginTextField(
                      autofillHints: const [AutofillHints.password],
                      controller: provider.passwordController,
                      hint: 'Password',
                      prefixIcon:HugeIcon(icon: HugeIcons.strokeRoundedLockPassword, size: 20),
                      obscureText: provider.obscurePassword,
                      enabled: !provider.disableFields,
                      focusNode: _passwordFocus,
                      textInputAction: TextInputAction.done,
                      hasError: passwordHasError,
                      autovalidateMode: _shouldValidate
                          ? AutovalidateMode.onUserInteraction
                          : AutovalidateMode.disabled,
                      validator: (value) {
                        if (provider.isLoadingDatabases || !_shouldValidate) {
                          return null;
                        }
                        if (value == null || value.isEmpty) {
                          return 'Password is required';
                        }
                        if (value.isEmpty) {
                          return 'Password must be at least 1 characters';
                        }
                        return null;
                      },
                      suffixIcon: IconButton(
                        icon: Icon(
                          provider.obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          color: Colors.black54,
                          size: 20,
                        ),
                        onPressed: provider.togglePasswordVisibility,
                      ),
                      onChanged: (val) {
                        setState(() {
                          passwordHasError = val.isEmpty || val.isEmpty;
                          if (inlineError != null) {
                            inlineError = null;
                          }
                        });
                      },
                      onFieldSubmitted: (_) async {
                        if (!(provider.isLoading ||
                            provider.isLoadingDatabases)) {
                          await _handleSubmit(provider);
                        }
                      },
                    ),
                    const SizedBox(height: 8),

                    // Forgot Password Button
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            dynamicRoute(
                              context,
                              ResetPasswordScreen(
                                url: widget.url,
                                database: widget.database,
                              ),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Forgot Password?',
                          style: GoogleFonts.manrope(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Error display
                    LoginErrorDisplay(error: inlineError),

                    // Sign In Button
                    LoginButton(
                      text: widget.isAddingAccount ? 'Add Account' : 'Sign In',
                      isLoading: provider.isLoading,
                      disabledBackgroundColor: Colors.black.withValues(alpha: 0.2),
                      disabledForegroundColor: Colors.white,
                      loadingWidget: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.isAddingAccount
                                ? 'Adding Account'
                                : 'Signing In',
                            style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(width: 12),
                          LoadingWidget(
                            color: Colors.white,
                            size: 28,
                            variant: LoadingVariant.staggeredDots,
                          ),
                        ],
                      ),
                      onPressed:
                          provider.isLoading || provider.isLoadingDatabases
                          ? null
                          : () async {
                              await _handleSubmit(provider);
                            },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
