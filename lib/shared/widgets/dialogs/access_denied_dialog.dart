import 'dart:developer';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import 'required_module_missing_dialog.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

enum AccessDeniedReason { portalUser, noFieldServiceAccess }

class AccessDeniedDialog extends StatelessWidget {
  final AccessDeniedReason reason;

  const AccessDeniedDialog({
    super.key,
    this.reason = AccessDeniedReason.noFieldServiceAccess,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final message = reason == AccessDeniedReason.portalUser
        ? 'Your account is a portal user and does not have access to this application. Please contact your administrator to update your Odoo access rights.'
        : 'Your account does not have Field Service access. Please contact your administrator to grant the required permissions.';

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: Center(
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 380),
          decoration: BoxDecoration(
            color: isDark ? AppColors.cardDark : Colors.white,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.15),
                blurRadius: 24,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 36),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF2A1520) : Colors.red[50],
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(28),
                    topRight: Radius.circular(28),
                  ),
                ),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF3D1A25) : Colors.red[100],
                      shape: BoxShape.circle,
                    ),
                    child: const HugeIcon(
                      icon: HugeIcons.strokeRoundedSquareLockPassword,
                      color: Colors.redAccent,
                      size: 48,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
                child: Column(
                  children: [
                    Text(
                      'Access Denied',
                      style: GoogleFonts.manrope(
                        fontWeight: FontWeight.w800,
                        fontSize: 22,
                        color: isDark ? Colors.white : Colors.black,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.manrope(
                        fontSize: 14,
                        color: isDark ? Colors.white60 : Colors.black54,
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shadowColor: Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(
                          'Dismiss',
                          style: GoogleFonts.manrope(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Whether [errorMessage] is one of the entitlement/configuration problems
/// that [showAccessDeniedDialog] renders as a popup (module missing, portal
/// user, no Field Service access) rather than plain inline form text.
bool isAccessDeniedMessage(String errorMessage) {
  final lower = errorMessage.toLowerCase();
  return lower.contains('module missing') ||
      lower.contains('portal') ||
      lower.contains('access denied');
}

Future<void> showAccessDeniedDialog(BuildContext context, String errorMessage) {
  final lower = errorMessage.toLowerCase();

  if (lower.contains('module missing')) {
    final message = errorMessage.replaceFirst(
      RegExp(r'^module missing:\s*', caseSensitive: false),
      '',
    );
    return showRequiredModuleMissingDialog(context, message);
  }

  if (lower.contains('portal')) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => const AccessDeniedDialog(
        reason: AccessDeniedReason.portalUser,
      ),
    );
  }

  if (lower.contains('access denied')) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => const AccessDeniedDialog(
        reason: AccessDeniedReason.noFieldServiceAccess,
      ),
    );
  }

  /// Anything else isn't an entitlement problem, so don't claim it is.
  /// This used to fall through to "Your account does not have Field
  /// Service access", which meant a purely local failure — most visibly
  /// "Session not found. Please try again." when secure storage had no
  /// saved password — was reported to the user as revoked Odoo access.
  /// Callers already route to login / server setup for these, which is
  /// the correct handling on its own.
  log('access_denied_dialog: not an access problem, no dialog shown: '
      '$errorMessage');
  return Future<void>.value();
}
