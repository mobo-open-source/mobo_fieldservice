import 'odoo_session_manager.dart';

/// The connected Odoo database's subscription/trial has expired. Odoo's own
/// server already refuses to authenticate once a database is truly expired,
/// raising this exact text as the login error -- this type lets callers
/// tell that apart from a plain wrong-password/wrong-database-name
/// rejection, which otherwise collapsed into the same generic
/// "check your credentials" message.
class DatabaseExpiredException implements Exception {
  const DatabaseExpiredException();

  /// User-facing text shown when the database has expired.
  static const String message =
      'This database has expired. Please contact your administrator or '
      'Odoo to renew the subscription.';

  @override
  String toString() => message;
}

/// Detects whether the connected Odoo database's subscription has expired.
class DatabaseExpiryService {
  const DatabaseExpiryService._();

  /// Whether an error message (an [OdooException.message] or a raw
  /// `e.toString()`) is Odoo's own "database expired" rejection rather than
  /// a wrong password or wrong database name.
  static bool looksLikeExpiryError(String message) {
    final m = message.toLowerCase();
    return m.contains('database has expired') ||
        m.contains('renew the subscription');
  }

  /// Proactively checks whether the connected database's subscription has
  /// expired, for an ALREADY-authenticated session. Odoo only starts
  /// refusing logins once truly expired (see [looksLikeExpiryError]), so
  /// without this a user already inside the app would keep working right up
  /// until their next login attempt, however much later that is. Mirrors
  /// the day-count rule Odoo's own web client uses to decide whether to
  /// show its expiry banner.
  static Future<bool> isExpired() async {
    final raw = await _expirationDate();
    if (raw == null || raw.isEmpty) return false;

    final match = RegExp(
      r'^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}):(\d{2}))?',
    ).firstMatch(raw.trim());
    if (match == null) return false;

    final parts = [
      for (var i = 1; i <= 6; i++) int.tryParse(match.group(i) ?? '') ?? 0,
    ];
    final expiry = DateTime.utc(
      parts[0], parts[1], parts[2], parts[3], parts[4], parts[5],
    );
    final daysLeft =
        expiry.difference(DateTime.now().toUtc()).inSeconds / 86400;
    return daysLeft.round() <= 0;
  }

  /// Reads `database.expiration_date` from the server's system parameters.
  ///
  /// Returns null when it is unset or cannot be read (reading it is restricted on many servers).
  static Future<String?> _expirationDate() async {
    try {
      final value = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'ir.config_parameter',
        'method': 'get_param',
        'args': ['database.expiration_date'],
        'kwargs': {},
      });
      if (value is String && value.isNotEmpty) return value;
    } catch (_) {
      // Reading this config parameter is admin-only on many installs --
      // that's fine, it just means this proactive check can't run for
      // everyone. The login-time rejection [looksLikeExpiryError] detects
      // still catches it once the database is truly expired.
    }
    return null;
  }

  /// Logs out and signals the caller to return to Server Setup if the
  /// currently active session's database has expired. Meant for app-resume
  /// and cold-start checks, so a mid-session expiry doesn't go unnoticed
  /// until the user happens to log out and back in.
  static Future<bool> enforceOnActiveSession() async {
    if (!await isExpired()) return false;
    await OdooSessionManager.logout();
    return true;
  }
}
