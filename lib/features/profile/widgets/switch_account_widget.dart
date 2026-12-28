import '../../../shared/widgets/animations/animations.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:odoo_rpc/odoo_rpc.dart' show OdooException;

import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../../app/app_entry.dart';
import '../../../core/services/session_service.dart';
import '../../../core/services/device_user_agent.dart';
import '../../../core/utils/server_url_utils.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/biometric_context_service.dart';
import '../../../shared/widgets/avatars/initials_avatar.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../dashboard/provider/check_in_provider.dart';
import '../../dashboard/provider/task_stats_provider.dart';
import '../../login/pages/credentials_screen.dart';
import '../../login/pages/otp_page.dart';
import '../../login/providers/login_provider.dart';
import '../../../core/routing/page_transition.dart';
import '../../../features/dashboard/provider/dashboard_task_provider.dart';
import '../../../features/tasks/provider/task_provider.dart';
import '../../../features/shifts/provider/shift_list_provider.dart';
import '../../../features/employee/provider/employee_provider.dart';
import '../../../features/map/provider/map_provider.dart';
import '../../../features/timesheet/provider/timesheet_list_provider.dart';
import '../../../features/dashboard/provider/timesheet_provider.dart';
import '../../login/pages/server_setup_screen.dart';
import '../../../shared/widgets/dialogs/access_denied_dialog.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../shared/widgets/dialogs/loading_dialog.dart';
import '../providers/profile_provider.dart';

/// Expandable Profile row listing the other saved accounts, from which the user
/// can switch to one, remove one or add a new account.
class SwitchAccountWidget extends StatelessWidget {
  const SwitchAccountWidget({super.key});

  /// Builds the "Switch Accounts" expansion tile: every stored account except the
  /// current one, an empty state when there are none, and the Add Account button.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color subtitleColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;
    final Color iconColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;

    return Consumer<SessionService>(
      builder: (context, sessionService, child) {
        final currentSession = sessionService.currentSession;

        // Identity is always the full (userId, serverUrl, database)
        // triple -- never userId alone. Odoo user ids are small
        // per-database integers (the first non-admin user is often the
        // same low id across separately-provisioned databases), so two
        // genuinely different accounts on different servers/databases can
        // easily share a numeric userId. A userId-only pre-filter used to
        // live here and silently dropped any OTHER account that happened
        // to share the current one's id, regardless of server/database --
        // exactly the "a genuinely different account sometimes doesn't
        // show up" symptom. `_isCurrentAccount` alone is both correct and
        // sufficient.
        final otherAccounts = sessionService.storedAccounts.where((account) {
          if (currentSession == null) return false;
          return !_isCurrentAccount(account, sessionService);
        }).toList();


        final accountCount = otherAccounts.length;

        return Theme(
          // Base this on the ambient theme instead of a bare ThemeData() --
          // a from-scratch ThemeData carries Flutter's default font
          // (Roboto) and default colour scheme, not the app's Manrope
          // text theme. That mismatched line-height made this row a
          // different height than the Settings/Logout ListTiles around
          // it, which is why its chevron sat higher than theirs instead
          // of on the same horizontal band. It also silently ignored dark
          // mode, since a bare ThemeData() is always light.
          data: Theme.of(context).copyWith(
            dividerColor: Colors.transparent,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
          ),
          child: ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            // Same content padding as the Settings/Logout ListTiles above
            // and below this row -- the vertical:4 override this used to
            // carry made this tile shorter than its siblings, so its icon
            // and chevron sat higher than theirs instead of on the same
            // horizontal band.
            tilePadding: const EdgeInsets.only(left: 16,right: 22),
            leading: HugeIcon(
              icon: HugeIcons.strokeRoundedUserSwitch,
              size: 22,
              color: iconColor,
            ),
            // A bare Icon, styled exactly like the Settings tile's chevron
            // above. Left to its default, ExpansionTile instead wraps its
            // arrow in a RotationTransition, which measures/positions
            // differently to a plain Icon and was the actual source of the
            // two chevrons sitting on different horizontal bands -- giving
            // this one the same widget shape as Settings' is what makes the
            // two rows line up.
            trailing: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: isDark ? Colors.grey[400] : Colors.black54,
            ),
            title: Text(
              'Switch Accounts',
              style: TextStyle(
                color: isDark ? Colors.white : Colors.black87,
                fontWeight: FontWeight.normal,
                fontSize: 16,
              ),
            ),
            subtitle: Text(
              accountCount > 0
                  ? '$accountCount other account${accountCount != 1 ? 's' : ''} available'
                  : 'Add multiple accounts to switch quickly',
              style: TextStyle(color: subtitleColor),
            ),
            children: [
              if (accountCount == 0)
                _buildEmptyState(context, sessionService)
              else
                ...otherAccounts.map(
                  (account) => _buildAccountTile(
                    context,
                    account,
                    sessionService,
                    isCurrent:
                        false, // Always false since we filtered out current
                  ),
                ),
              _buildAddAccountButton(context),
            ],
          ),
        );
      },
    );
  }

  /// Returns true when [account] is the signed-in account, comparing user id,
  /// normalized server URL and database together.
  bool _isCurrentAccount(
    Map<String, dynamic> account,
    SessionService sessionService,
  ) {
    final currentSession = sessionService.currentSession;
    if (currentSession == null) return false;

    // `serverUrl` is normalized on both sides before comparing -- a raw
    // `==` here previously meant the SAME server, saved via two different
    // screens (e.g. one with a trailing slash, one without), compared as
    // unequal. That let a stale duplicate row for the account you're
    // already on fail to match, so it stayed visible as an "other"
    // account in its own switch list.
    return account['userId']?.toString() == currentSession.userId.toString() &&
        normalizeServerUrl(account['serverUrl']?.toString() ?? '') ==
            normalizeServerUrl(currentSession.serverUrl) &&
        account['database'] == currentSession.database;
  }

  /// Builds the placeholder shown when no other account is saved.
  Widget _buildEmptyState(BuildContext context, SessionService sessionService) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Theme.of(context).primaryColor.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: HugeIcon(
              icon: HugeIcons.strokeRoundedUserAdd01,
              size: 30,
              color: Theme.of(context).primaryColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'No Other Accounts',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Add multiple accounts to switch between them quickly',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 14,
              color: isDark ? Colors.grey[400] : Colors.grey[600],
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the row for one saved account: avatar, name, database, a re-auth
  /// warning when needed and, unless [isCurrent], a remove menu. Tapping the row
  /// switches to the account.
  Widget _buildAccountTile(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService, {
    required bool isCurrent,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isCurrent
            ? (isDark ? Colors.blue[900]!.withOpacity(0.3) : Colors.blue[50])
            : (isDark ? Colors.grey[800] : Colors.grey[50]),
        border: Border.all(
          color: isCurrent
              ? (isDark ? Colors.blue[700]! : Colors.blue[300]!)
              : (isDark ? Colors.grey[700]! : Colors.grey[200]!),
          width: isCurrent ? 2 : 1,
        ),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: _buildUserAvatar(account, isCurrent, isDark),
        title: Row(
          children: [
            Expanded(
              child: Text(
                account['userName'] ?? 'Unknown User',
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black87,
                  fontSize: 14,
                  fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
            if (isCurrent)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark ? Colors.blue[700] : Colors.blue[600],
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle, size: 14, color: Colors.white),
                    const SizedBox(width: 4),
                    Text(
                      'Current',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 4),
            Text(
              account['database'] ?? 'Unknown Database',
              style: TextStyle(
                color: isDark ? Colors.grey[400] : Colors.grey[600],
                fontSize: 12,
              ),
            ),
            if (!isCurrent &&
                (account['needsReauth']?.toString() == 'true' ||
                    account['password']?.toString().isEmpty == true))
              Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 12,
                    color: Colors.orange[600],
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Needs re-authentication',
                    style: TextStyle(
                      color: Colors.orange[600],
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
          ],
        ),

        // Overflow menu carrying the destructive action. Offered only for
        // accounts other than the signed-in one -- the active account is
        // re-stored from the live session on launch, so removing it here
        // would just come straight back.
        trailing: isCurrent
            ? null
            : PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert,
                  color: isDark ? Colors.grey[400] : Colors.grey[600],
                  size: 18,
                ),
                // Material 3 tints an elevated surface's background with
                // the theme's primary colour by default ("surface tint").
                // On this app's crimson primary that showed up as a pink
                // wash behind the Remove item -- pin the panel to a plain
                // surface colour instead.
                color: isDark ? Colors.grey[850] : Colors.white,
                surfaceTintColor: Colors.transparent,
                onSelected: (value) async {
                  if (value == 'remove') {
                    await _removeAccount(context, account, sessionService);
                  }
                },
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'remove',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline,
                          size: 18,
                          color: Colors.red[600],
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Remove',
                          style: TextStyle(
                            color: Colors.red[600],
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

        // The whole row switches, now that the trailing slot belongs to the
        // menu instead of a "Switch" button.
        onTap: isCurrent
            ? null
            : () async {
                await _switchAccount(context, account, sessionService);
              },
      ),
    );
  }

  /// Builds the Add Account button, which opens the server setup flow in
  /// adding-account mode.
  Widget _buildAddAccountButton(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: () {
          // Use current session's server URL and database like sales_app1
          final sessionService = Provider.of<SessionService>(
            context,
            listen: false,
          );


          final current = sessionService.currentSession;

          Navigator.push(context, dynamicRoute(context, ServerSetupScreen(isAddingAccount: true,)));
        },
        icon: const HugeIcon(icon:HugeIcons.strokeRoundedUserAdd01, size: 18),
        label: const Text('Add Account'),
        style: ElevatedButton.styleFrom(
          backgroundColor: Theme.of(context).primaryColor,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(vertical: 16),
        ),
      ),
    );
  }

  /// Switches to [account] behind a loading dialog.
  ///
  /// Accounts flagged for re-authentication, or stored without a password, go
  /// straight to the credentials screen. On failure the user is routed by cause:
  /// access denied dialog, TOTP screen for 2FA, credentials screen for bad
  /// credentials, otherwise a generic error dialog.
  Future<void> _switchAccount(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    // Check if account needs re-authentication
    final needsReauth = account['needsReauth']?.toString() == 'true';
    final hasEmptyPassword = account['password']?.toString().isEmpty == true;

    if (needsReauth || hasEmptyPassword) {
      Navigator.push(
        context,
        dynamicRoute(
          context,
          CredentialsScreen(
            url: account['serverUrl'] ?? '',
            database: account['database'] ?? '',
            prefilledUsername: account['username'] ?? account['userName'],
          ),
        ),
      );
      return;
    }

    LoadingDialog.show(context, message: 'Switching Account...');

    try {
      await _performDirectAccountSwitch(context, account, sessionService);
    } catch (e) {
      if (context.mounted) {
        LoadingDialog.hide(context);

        final errorStr = e.toString();

        // Access denied (portal user or no FSM group)
        if (errorStr.contains('__access_denied__:')) {
          final message = errorStr.replaceFirst(
            RegExp(r'.*__access_denied__:'),
            '',
          );
          showAccessDeniedDialog(context, message);
          return;
        }

        // The account has 2FA and its stored session is no longer usable,
        // so the password step alone can't finish the switch — send the
        // user to the TOTP screen to enter a code.
        //
        // Matched by TYPE, not by substring: MfaRequiredException's message
        // contains the word "authentication", so the generic check below
        // used to classify it as bad credentials and drop the user on the
        // full sign-in screen instead.
        if (e is MfaRequiredException) {
          _promptForTotp(context, account, sessionService);
          return;
        }

        // A web page, or a fault of Odoo's own, is not a refused sign-in,
        // whatever words its text contains.
        final serverFailed =
            e is FormatException ||
            (e is OdooException && !errorStr.contains('AccessDenied'));

        // Handle re-authentication case
        if (!serverFailed &&
            (errorStr.toLowerCase().contains('authentication') ||
                errorStr.toLowerCase().contains('password') ||
                errorStr.toLowerCase().contains('credentials'))) {
          Navigator.push(
            context,
            dynamicRoute(
              context,
              CredentialsScreen(
                url: account['serverUrl'] ?? '',
                database: account['database'] ?? '',
                prefilledUsername: account['username'] ?? account['userName'],
              ),
            ),
          );
        } else {
          _showErrorDialog(
            context,
            'Switch Failed',
            _parseAccountSwitchError(errorStr),
          );
        }
      }
    }
  }

  /// Removes [account] from the saved accounts after confirmation, matching it by
  /// user id, normalized server URL and database, and reports the outcome.
  Future<void> _removeAccount(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final confirmed = await CommonDialog.confirm(
      context,
      title: 'Remove Account',
      message:
          'Are you sure you want to remove ${account['userName']} from your saved accounts?',
      confirmText: 'Remove',
      cancelText: 'Cancel',
      destructive: true,
      icon: HugeIcons.strokeRoundedDelete02,
    );

    if (confirmed != true) return;

    // Match on the full identity, not just the user id: the same id belongs
    // to different people on different servers/databases, so matching on it
    // alone can delete the wrong entry. `serverUrl` is normalized on both
    // sides for the same reason as `_isCurrentAccount` above -- a raw `==`
    // can fail to match a legacy, differently-formatted duplicate row for
    // what is otherwise the identical account.
    final accountIndex = sessionService.storedAccounts.indexWhere(
      (stored) =>
          stored['userId']?.toString() == account['userId']?.toString() &&
          normalizeServerUrl(stored['serverUrl']?.toString() ?? '') ==
              normalizeServerUrl(account['serverUrl']?.toString() ?? '') &&
          stored['database'] == account['database'],
    );

    if (accountIndex == -1) {
      if (context.mounted) {
        CustomSnackbar.show(
          context: context,
          title: 'Not Found',
          message: 'That account is no longer saved on this device',
          type: SnackbarType.error,
        );
      }
      return;
    }

    await sessionService.removeStoredAccount(accountIndex);

    if (context.mounted) {
      CustomSnackbar.show(
        context: context,
        title: 'Success',
        message: 'Account ${account['userName']} removed',
        type: SnackbarType.success,
      );
    }
  }

  /// Builds the circular, bordered avatar for [account].
  Widget _buildUserAvatar(
    Map<String, dynamic> account,
    bool isCurrent,
    bool isDark,
  ) {
    final serverUrl = account['serverUrl'] as String?;
    final userId = account['userId'];

    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: isDark ? Colors.grey[600]! : Colors.grey[300]!,
          width: 2,
        ),
      ),
      child: ClipOval(
        child: _buildAvatarImage(serverUrl, userId, isCurrent, isDark, account),
      ),
    );
  }

  /// Returns the avatar image for an account.
  ///
  /// Uses the stored base64 photo when present; otherwise loads the user's image
  /// from the server with that account's own session cookie and a cache key scoped
  /// to server, database and user, so accounts never show each other's photo.
  /// Falls back to initials.
  Widget _buildAvatarImage(
    String? serverUrl,
    dynamic userId,
    bool isCurrent,
    bool isDark, [
    Map<String, dynamic>? account,
  ]) {
    // Prefer stored base64 image if available
    final imageBase64 = account != null
        ? account['imageBase64'] as String?
        : null;
    if (imageBase64 != null && imageBase64.isNotEmpty) {
      try {
        return Image.memory(
          const Base64Decoder().convert(imageBase64),
          frameBuilder: fadeInFrame,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) {
            return InitialsAvatar(
              name: account?['userName'] as String?,
              diameter: 40,
            );
          },
        );
      } catch (e) {
      }
    }

    if (serverUrl == null || userId == null) {
      return _buildDefaultAvatar(isCurrent, isDark, account);
    }

    // Try avatar URL
    final avatarUrl =
        '$serverUrl/web/image?model=res.users&id=$userId&field=image_128';

    // This request MUST be scoped to this row's own account, not whatever
    // session the shared HTTP client is currently carrying -- without an
    // explicit session cookie, Odoo resolves the request against the
    // ambient/active session and can happily serve back a DIFFERENT
    // account's photo for this row (see the `sessionId` this account was
    // stored with, in `SessionService.storeAccount`). The cache key is
    // likewise scoped to server+database+user (not a per-build timestamp,
    // which defeated caching entirely) so two different accounts can never
    // collide on the same cached image even if their numeric user ids
    // happen to coincide across databases -- mirrors the pattern already
    // used for customer avatars in `customer_typeahead_field.dart`.
    final sessionId = account?['sessionId'] as String?;
    final database = account?['database'] as String?;

    return CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
      imageUrl: avatarUrl,
      cacheKey: '${serverUrl}_${database}_${userId}_avatar',
      httpHeaders: (sessionId != null && sessionId.isNotEmpty)
          ? {
              'Cookie': 'session_id=$sessionId',
              'User-Agent': DeviceUserAgent.value,
              ...OdooSessionManager.skipSessionRotationHeader,
            }
          : null,
      fit: BoxFit.cover,
      placeholder: (context, url) {
        return Container(
          color: isDark ? Colors.grey[700] : Colors.grey[100],
          child: HugeIcon(
            icon:
            HugeIcons.strokeRoundedUser,
            size: 20,
            color: isDark ? Colors.grey[400] : Colors.grey[600],
          ),
        );
      },
      errorWidget: (context, url, error) {
        return _buildDefaultAvatar(isCurrent, isDark, account);
      },
    );
  }

  /// Builds the initials avatar used when no photo is available.
  Widget _buildDefaultAvatar(
    bool isCurrent,
    bool isDark, [
    Map<String, dynamic>? account,
  ]) {
    return InitialsAvatar(
      name: account?['userName'] as String?,
      diameter: 40,
    );
  }

  /// Switches the app to [account] without user input.
  ///
  /// Marks an account operation (suppressing the biometric prompt), clears the
  /// outgoing account's scoped state, then first tries to restore the account's
  /// stored session and falls back to a password sign-in after an access check.
  /// The new session is saved and [_finishSwitch] completes the switch; on failure
  /// the account operation is ended and the error rethrown.
  Future<void> _performDirectAccountSwitch(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final biometricContext = BiometricContextService();
    biometricContext.startAccountOperation('account_switch');

    try {
      String? password;

      final username =
          account['username']?.toString() ?? account['userName']?.toString();
      final serverUrl = account['serverUrl']?.toString() ?? '';
      final database = account['database']?.toString() ?? '';

      // Try to retrieve password. Absence is no longer fatal on its own —
      // the stored-session path below needs no password at all, which is
      // what makes switching into a 2FA account possible.
      password = await sessionService.retrievePasswordWithMultiplePatterns(
        account,
      );

      // Drop the outgoing account's cached lists, queued writes and
      // company selection BEFORE the new session goes live, so none of it
      // can be read or replayed against the incoming database. Switching
      // used to clear none of this.
      await OdooSessionManager.clearAccountScopedState();

      // ── Preferred path: reuse this account's stored session cookie ─────
      //
      // A password re-auth can NEVER complete for a 2FA account: Odoo
      // answers `/web/session/authenticate` with `{'uid': null}` while the
      // second factor is pending, which this app surfaces as
      // [MfaRequiredException]. Switching therefore has to restore the
      // session that was already verified at login time. Odoo keeps a
      // session valid for SESSION_LIFETIME (7 days in 17, 18 and 19), and
      // `get_session_info` only reports a real `uid` once MFA has actually
      // passed — so a non-null `uid` here proves the session is still
      // fully authenticated, with no code to re-enter.
      //
      // This runs for non-2FA accounts too: it's one cheap RPC and saves
      // them a needless password round-trip.
      final storedSessionId = account['sessionId']?.toString();
      if (storedSessionId != null && storedSessionId.isNotEmpty) {
        final restored = await _restoreStoredSession(
          context: context,
          serverUrl: serverUrl,
          database: database,
          username: username ?? '',
          password: password ?? '',
          sessionId: storedSessionId,
        );

        if (restored) {
          await _finishSwitch(context, sessionService, biometricContext);
          return;
        }

        // The server ended this session (Odoo's Preferences → Devices → Log
        // out, a password change, `db_name` moving to another database). A
        // session ended on purpose is not replaced by a password sign-in:
        // _switchAccount sends the user to sign in again.
        throw Exception(
          'The saved session has ended: authentication required.',
        );
      }

      // ── Fallback: no stored session ────────────────────────────────────
      // Only a password sign-in is left. For a 2FA account this raises
      // [MfaRequiredException], which _switchAccount turns into the TOTP
      // screen rather than a full sign-in.
      if (password == null || password.isEmpty) {
        throw Exception('No password found for account');
      }

      // Check portal user and Field Service access BEFORE authenticate()
      // so _cachedSession is never overwritten with an unauthorized user.
      final accessError = await OdooSessionManager.checkUserAccess(
        serverUrl: serverUrl,
        database: database,
        username: username ?? '',
        password: password,
      );
      if (accessError != null) {
        throw Exception('__access_denied__:$accessError');
      }

      final newSession = await OdooSessionManager.authenticate(
        serverUrl: serverUrl,
        database: database,
        username: username ?? '',
        password: password,
      );
      if (newSession == null) throw Exception('Authentication failed');

      final selectedCompany = newSession.companyId;
      final fixedSession = newSession.copyWith(
        selectedCompanyId: selectedCompany,
        allowedCompanyIds: newSession.allowedCompanyIds,
      );

      // Save corrected session
      await fixedSession.saveToPrefs();
      await OdooSessionManager.updateSession(fixedSession);
      sessionService.updateSession(fixedSession);

      await _finishSwitch(context, sessionService, biometricContext);
    } catch (e) {
      biometricContext.endAccountOperation('account_switch');
      rethrow;
    }
  }

  /// Sends the user to the TOTP screen for [account], pre-filled with its
  /// stored credentials, so a 2FA switch can be completed with a code
  /// instead of a full sign-in. On success TotpPage saves the session and
  /// routes on to AppEntry itself, exactly as it does after a login.
  Future<void> _promptForTotp(
    BuildContext context,
    Map<String, dynamic> account,
    SessionService sessionService,
  ) async {
    final password =
        await sessionService.retrievePasswordWithMultiplePatterns(account) ?? '';
    if (!context.mounted) return;

    final serverUrl = account['serverUrl']?.toString() ?? '';

    Navigator.push(
      context,
      dynamicRoute(
        context,
        TotpPage(
          serverUrl: serverUrl,
          database: account['database']?.toString() ?? '',
          username: account['username']?.toString() ??
              account['userName']?.toString() ??
              '',
          password: password,
          protocol: serverUrl.startsWith('http://') ? 'http://' : 'https://',
        ),
      ),
    );
  }

  /// Restores [sessionId] as the live session without a password.
  ///
  /// Returns true when the stored session was still fully authenticated
  /// server-side and is now the active one. Returns false when the server
  /// says it can't be used (ended, rotated away, belongs to another
  /// database). Throws when the server can't be reached or can't tell,
  /// and `__access_denied__:` when the session is valid but the account may
  /// not use this app.
  Future<bool> _restoreStoredSession({
    required BuildContext context,
    required String serverUrl,
    required String database,
    required String username,
    required String password,
    required String sessionId,
  }) async {
    // Throws when the server can't tell, and the switch fails as it is: only
    // a session Odoo no longer has (expired, MFA-pending) needs a sign-in.
    final info = await OdooSessionManager.sessionInfoOf(
      serverUrl: serverUrl,
      sessionId: sessionId,
    );
    if (info == null) return false;

    final uid = info['uid'];
    if (uid == null || uid == false) return false;

    // A session is bound to exactly one database (Odoo derives its token
    // from that database's `database.secret`), so refuse a cookie whose
    // session_info reports a different db than the account being switched
    // into — restoring it would point the app at the wrong data set.
    final sessionDb = info['db']?.toString();
    if (sessionDb != null && sessionDb.isNotEmpty && sessionDb != database) {
      return false;
    }

    if (!context.mounted) return false;

    // Reuses the exact same path the 2FA login uses to turn a
    // get_session_info payload into a saved session, including the
    // portal-user / Field-Service access check.
    final accessError =
        await context.read<LoginProvider>().onLoginSuccessFromSession(
              info,
              login: username,
              password2: password,
              serverUrls: serverUrl,
              databses: database,
              sessionId: sessionId,
            );

    if (accessError != null) {
      throw Exception('__access_denied__:$accessError');
    }

    return true;
  }

  /// Shared tail for both switch paths: refresh per-account state, wipe the
  /// outgoing account's provider state, and land back on [AppEntry].
  Future<void> _finishSwitch(
    BuildContext context,
    SessionService sessionService,
    BiometricContextService biometricContext,
  ) async {
    if (!context.mounted) return;

    // No explicit refetch here: this route (and `context`) is about to be
    // removed by the `pushAndRemoveUntil` below, so a post-frame callback
    // registered against it would never actually fire -- `AppEntry`'s
    // fresh `HomeScaffold.initState()` reliably does this same
    // `CompanyProvider.initialize()` / `ProfileProvider.fetchUserProfile()`
    // pair once it mounts.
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

    Navigator.pop(context);
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const AppEntry()),
      (_) => false,
    );

    biometricContext.endAccountOperation('account_switch');
  }

  /// Maps a raw switch error message to a short user-facing explanation.
  String _parseAccountSwitchError(String error) {
    final errorLower = error.toLowerCase();

    if (errorLower.contains('access denied') ||
        errorLower.contains('invalid login') ||
        errorLower.contains('authentication failed') ||
        errorLower.contains('wrong login/password') ||
        errorLower.contains('invalid username or password') ||
        errorLower.contains('login failed')) {
      return 'Authentication failed. This account may need re-authentication.';
    }

    if (errorLower.contains('database') && errorLower.contains('not found')) {
      return 'Database not found. Please check your server configuration.';
    }

    if (errorLower.contains('connection') ||
        errorLower.contains('network') ||
        errorLower.contains('timeout') ||
        errorLower.contains('unreachable')) {
      return 'Unable to connect to server. Please check your internet connection.';
    }

    if (errorLower.contains('500') ||
        errorLower.contains('internal server error')) {
      return 'Server error occurred. Please try again later.';
    }

    if (errorLower.contains('permission') || errorLower.contains('access')) {
      return 'Access denied. Please check your user permissions.';
    }

    return 'Failed to switch account. Please try again or re-add this account.';
  }

  /// Shows an error dialog with a Close button.
  void _showErrorDialog(BuildContext context, String title, String message) {
    showDialog(
      context: context,
      builder: (dialogContext) => CommonDialog(
        title: title,
        message: message,
        icon: HugeIcons.strokeRoundedAlertCircle,
        destructivePrimary: true,
        primaryLabel: 'Close',
        onPrimary: () => Navigator.pop(dialogContext),
      ),
    );
  }
}
