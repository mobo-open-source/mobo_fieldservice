import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/app_entry.dart';
import '../../../core/services/database_expiry_service.dart';
import '../../../core/services/secure_storage_service.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import '../providers/login_provider.dart';
import '../services/odoo_totp_service.dart';
import 'login_layout.dart';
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

/// Two-factor (TOTP) step of login.
///
/// Talks to Odoo's own `/web/login/totp` endpoint over plain HTTP via
/// [OdooTotpService] — see that class for why this contract is identical on
/// Odoo 17, 18 and 19, and for what replaced the previous hidden-WebView
/// implementation.
class TotpPage extends StatefulWidget {
  /// Server URL the user is signing in to.
  final String serverUrl;
  /// Database the user is signing in to.
  final String database;
  /// Login name entered on the credentials screen.
  final String username;
  /// Password entered on the credentials screen; replayed to start the MFA session.
  final String password;
  /// Connection protocol selected during login (passed through from [LoginProvider]).
  final String protocol;

  /// The half-signed-in session from signing in through Odoo's login form on
  /// a server that picks its own database ([database] is empty then). The
  /// code is posted on it, so the password is not sent a second time.
  final String? pendingSessionId;

  const TotpPage({
    super.key,
    required this.serverUrl,
    required this.database,
    required this.username,
    required this.password,
    required this.protocol,
    this.pendingSessionId,
  });

  @override
  State<TotpPage> createState() => _TotpPageState();
}

/// State for [TotpPage]; manages the pending MFA session and the code submission.
class _TotpPageState extends State<TotpPage> {
  /// Controller for the six-digit code field.
  final _totpController = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  /// HTTP client used to start the MFA session and verify the code.
  final _totpService = OdooTotpService();

  /// Error text shown above the Authenticate button, or null.
  String? _error;
  /// True while a code is being verified; locks the form and back button.
  bool _verifying = false;
  /// Whether the code field is non-empty, which enables the Authenticate button.
  bool _isButtonEnabled = false;

  /// The MFA-pending `session_id` from the password step. Odoo requires the
  /// code to be posted on the *same* session that holds `pre_uid`, so this
  /// is established once up front and reused for each attempt.
  String? _pendingSessionId;
  /// In-flight or completed request for the pending session, shared by warm-up and later submits.
  Future<String?>? _pendingSessionFuture;
  /// Set by [_startPendingSession] when the password step itself failed for
  /// a reason worth telling apart from a generic connectivity problem (e.g.
  /// the database has expired) -- surfaced by [_submitTotp] instead of its
  /// default "could not reach the server" message.
  String? _pendingSessionError;

  @override
  void initState() {
    super.initState();
    final handedOver = widget.pendingSessionId;
    if (handedOver != null) {
      _pendingSessionId = handedOver;
      return;
    }
    // Warm the pending session in the background so the first Authenticate
    // press doesn't pay for it. Deliberately does NOT surface an error if
    // it fails — the user hasn't done anything yet, so an error banner on
    // arrival would be noise. A failure here is retried (and only then
    // reported) when they actually submit a code, in _ensurePendingSession.
    _pendingSessionFuture = _startPendingSession();
  }

  /// Runs the password step to obtain an MFA-pending session id.
  ///
  /// Returns null on failure without throwing; an expired database is recorded in
  /// [_pendingSessionError] so [_submitTotp] can report it.
  Future<String?> _startPendingSession() async {
    try {
      _pendingSessionError = null;
      final sessionId = await _totpService.startMfaSession(
        serverUrl: widget.serverUrl,
        database: widget.database,
        username: widget.username,
        password: widget.password,
      );
      _pendingSessionId = sessionId;
      return sessionId;
    } on DatabaseExpiredException {
      _pendingSessionError = DatabaseExpiredException.message;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Returns a usable MFA-pending session id, retrying the password step
  /// once if the warm-up in initState didn't produce one.
  Future<String?> _ensurePendingSession() async {
    if (_pendingSessionId != null) return _pendingSessionId;

    final warmed = await (_pendingSessionFuture ?? _startPendingSession());
    if (warmed != null) return warmed;

    // Retry once — the warm-up may have raced app start or a brief
    // connectivity blip.
    _pendingSessionFuture = _startPendingSession();
    return _pendingSessionFuture;
  }

  /// Drops the pending session so the next attempt re-runs the password
  /// step from scratch.
  ///
  /// Both the id *and* the cached future have to go: leaving the future
  /// behind would make [_ensurePendingSession] hand back the very session
  /// that was just discarded (it completed with that value), so every
  /// later attempt would keep reusing a dead session and keep failing.
  void _invalidatePendingSession() {
    _pendingSessionId = null;
    _pendingSessionFuture = null;
  }

  /// Validates the entered code, verifies it and completes the login.
  ///
  /// On success finalizes the session, resets feature providers and opens the app
  /// entry; an access-denied account shows a dialog and returns to the previous
  /// screen. A wrongly typed code keeps the pending session for another try.
  Future<void> _submitTotp() async {
    if (_verifying) return;

    final totp = _totpController.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(totp)) {
      setState(() => _error = 'Please enter a valid 6-digit code');
      return;
    }

    setState(() {
      _verifying = true;
      _error = null;
    });

    try {
      final sessionId = await _ensurePendingSession();
      if (!mounted) return;

      if (sessionId == null) {
        setState(() {
          _error = _pendingSessionError ??
              'Could not reach the server. Please check your connection and try again.';
        });
        return;
      }

      final result = await _totpService.verifyCode(
        serverUrl: widget.serverUrl,
        database: widget.database,
        sessionId: sessionId,
        code: totp,
      );
      if (!mounted) return;

      if (!result.success) {
        // A rejected code leaves the session usable: Odoo only rotates it
        // on success (`finalize()` sets should_rotate), and a failed
        // attempt just re-renders the form with `pre_uid` still on the
        // session — so the next try can reuse it, and typing a correct
        // code after one or two wrong ones works without re-running the
        // password step. Any other failure (expired session, transport
        // error) means the session can't be trusted, so drop it and let
        // the next submit establish a fresh one.
        if (!result.codeRejected) _invalidatePendingSession();
        setState(() {
          _error = result.errorMessage ??
              'Invalid authentication code. Please try again.';
        });
        return;
      }

      final accessError = await _finalizeLogin(
        sessionId: result.sessionId!,
        sessionInfo: result.sessionInfo!,
      );
      if (!mounted) return;

      if (accessError != null) {
        // Correct code, but the account itself can't use this app (portal
        // user, or the server is missing a required module/group). The
        // session was already logged back out inside
        // onLoginSuccessFromSession, so just surface why and return to the
        // credentials screen rather than continuing on to AppEntry. Await
        // the dialog before popping: showDialog pushes onto the same
        // Navigator this page lives in, so popping immediately after
        // firing it (without awaiting) would pop the dialog itself back
        // off instead of this page, dismissing it before it's even seen.
        await showAccessDeniedDialog(context, accessError);
        if (!mounted) return;
        Navigator.of(context).pop();
        return;
      }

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
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const AppEntry()),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Authentication failed. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  /// Persists the verified session and hands it to [LoginProvider].
  ///
  /// Returns null on a fully usable session, or an access-denied message
  /// (portal user / missing module or group) if [LoginProvider] rejected it
  /// — see [LoginProvider.onLoginSuccessFromSession].
  Future<String?> _finalizeLogin({
    required String sessionId,
    required Map<String, dynamic> sessionInfo,
  }) async {
    // Empty when the server picked the database itself; the session knows it.
    final database = widget.database.isNotEmpty
        ? widget.database
        : '${sessionInfo['db'] ?? ''}';
    if (database.isEmpty) {
      throw Exception('The server did not report its database.');
    }
    final prefs = await SharedPreferences.getInstance();
    await SecureStorageService.instance.writeSessionId(sessionId);
    await prefs.setString('username', widget.username);
    await prefs.setString('url', widget.serverUrl);
    await prefs.setString('database', database);
    await prefs.setBool('isLoggedIn', true);
    await prefs.setInt('loginTimestamp', DateTime.now().millisecondsSinceEpoch);

    if (!mounted) return null;
    return context.read<LoginProvider>().onLoginSuccessFromSession(
      sessionInfo,
      login: widget.username,
      password2: widget.password,
      serverUrls: widget.serverUrl,
      databses: database,
      sessionId: sessionId,
    );
  }

  @override
  void dispose() {
    _totpController.dispose();
    _totpService.dispose();
    super.dispose();
  }

  /// Builds the page: background, back button, header and code form.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: Container(
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[950] : Colors.grey[50],
                  image: DecorationImage(
                    image: const AssetImage('assets/images/loginbg.png'),
                    fit: BoxFit.cover,
                    colorFilter: ColorFilter.mode(
                      isDark ? Colors.black : Colors.white,
                      BlendMode.dstATop,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              bottom: false,
              child: IgnorePointer(
                ignoring: _verifying,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(32),
                    child: Container(
                      height: 64,
                      width: 64,
                      alignment: Alignment.center,
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedArrowLeft01,
                        color: _verifying ? Colors.white54 : Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildHeader(),
                const SizedBox(height: 20),
                _buildForm(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the icon, title, instruction text and server label shown above the form.
  Widget _buildHeader() {
    return Column(
      children: [
        const HugeIcon(
          icon: HugeIcons.strokeRoundedTwoFactorAccess,
          color: Colors.white,
          size: 48,
        ),
        const SizedBox(height: 24),
        Text(
          'Two-factor Authentication',
          style: GoogleFonts.montserrat(
            fontWeight: FontWeight.w600,
            color: Colors.white,
            fontSize: 25,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Text(
          'To login, enter below the six-digit authentication code provided by your Authenticator app.',
          style: GoogleFonts.montserrat(
            fontSize: 14,
            color: Colors.white70,
            height: 1.4,
          ),
          textAlign: TextAlign.center,
        ),
        if (widget.serverUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            'Server: ${widget.serverUrl}',
            style: GoogleFonts.manrope(
              fontSize: 12,
              color: Colors.white60,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  /// Builds the code field, the animated error row and the Authenticate button.
  Widget _buildForm() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LoginTextField(
            controller: _totpController,
            hint: 'Enter TOTP Code',
            keyboardType: TextInputType.number,
            enabled: !_verifying,
            prefixIcon:
                const HugeIcon(icon: HugeIcons.strokeRoundedSmsCode, size: 20),
            validator: (value) {
              if (value == null || value.trim().isEmpty) {
                return 'TOTP is required';
              }
              return null;
            },
            onChanged: (value) {
              setState(() {
                _isButtonEnabled = value.trim().isNotEmpty;
                _formKey.currentState?.validate();
                if (_error != null) _error = null;
              });
            },
            errorStyle: const TextStyle(color: Colors.white),
            errorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.red[900]!, width: 1.0),
            ),
            focusedErrorBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.white, width: 1.5),
            ),
          ),
          const SizedBox(height: 10),
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            height: _error != null ? 48 : 0,
            child: _error != null
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        const HugeIcon(
                          icon: HugeIcons.strokeRoundedAlertCircle,
                          color: Colors.white,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: GoogleFonts.manrope(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed:
                  (_verifying || !_isButtonEnabled) ? null : _submitTotp,
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.black.withValues(alpha: 0.2),
                disabledForegroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _verifying
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Authenticating',
                          style: GoogleFonts.manrope(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 12),
                        LoadingAnimationWidget.staggeredDotsWave(
                          color: Colors.white,
                          size: 28,
                        ),
                      ],
                    )
                  : Text(
                      'Authenticate',
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
