import 'dart:convert';

import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/secure_storage_service.dart';
import '../utils/server_url_utils.dart';

/// Extended session model with app-specific metadata
class AppSessionData {
  /// The underlying `odoo_rpc` session (session id, user and company ids, server version).
  final OdooSession odooSession;
  /// Account password, kept so the session can be re-authenticated when it expires.
  final String password;
  /// Normalized base URL of the Odoo server.
  final String serverUrl;
  /// Name of the Odoo database the user signed in to.
  final String database;
  /// When the session should be treated as expired, or null when unknown.
  final DateTime? expiresAt;
  /// Company chosen in the company switcher, or null to use the session's default.
  final int? selectedCompanyId;
  /// Ids of the companies the user has selected as active (`allowed_company_ids`).
  final List<int> allowedCompanyIds;
  /// Whether the user belongs to the stock (inventory) group.
  final bool isStockUser;
  /// Odoo server version string, used to pick version-specific RPC shapes.
  final String? version;

  const AppSessionData({
    required this.odooSession,
    required this.password,
    required this.serverUrl,
    required this.database,
    this.expiresAt,
    this.selectedCompanyId,
    this.allowedCompanyIds = const [],
    this.isStockUser = false,
    this.version
  });

  /// Whether [expiresAt] is set and already in the past.
  bool get isExpired =>
      expiresAt != null ? DateTime.now().isAfter(expiresAt!) : false;

  /// Login name of the signed-in user.
  String get userLogin => odooSession.userLogin;
  /// Odoo `res.users` id of the signed-in user.
  int get userId => odooSession.userId;
  /// Odoo session id (cookie value).
  String get sessionId => odooSession.id;
  /// The active company: [selectedCompanyId] when set, otherwise the session's company.
  int get companyId => selectedCompanyId ?? odooSession.companyId;

  /// Returns a copy with the given fields replaced; omitted fields keep their current value.
  AppSessionData copyWith({
    OdooSession? odooSession,
    String? password,
    String? serverUrl,
    String? database,
    DateTime? expiresAt,
    int? selectedCompanyId,
    List<int>? allowedCompanyIds,
    bool? isStockUser,
    String? version,
  }) {
    return AppSessionData(
        odooSession: odooSession ?? this.odooSession,
        password: password ?? this.password,
        serverUrl: serverUrl ?? this.serverUrl,
        database: database ?? this.database,
        expiresAt: expiresAt ?? this.expiresAt,
        selectedCompanyId: selectedCompanyId ?? this.selectedCompanyId,
        allowedCompanyIds: allowedCompanyIds ?? this.allowedCompanyIds,
        isStockUser: isStockUser ?? this.isStockUser,
        version: version??this.version
    );
  }

  /// Shared-preferences key of the saved [OdooSession] fields (without its id).
  static const odooSessionPrefKey = 'odoo_session';

  /// Persists the session so it survives an app restart.
  ///
  /// Public fields go to shared preferences; the session id and the password
  /// go to secure storage (the password under a key scoped to server,
  /// database and user id, see [SecureStorageService.passwordKey]).
  Future<void> saveToPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    // The session id is a credential: secure storage only. Drops any copy
    // an older version left in shared preferences.
    await SecureStorageService.instance.writeSessionId(odooSession.id);
    await prefs.remove('sessionId');
    await prefs.setString('userLogin', odooSession.userLogin);
    await prefs.setString('database', database);
    await prefs.setString('serverUrl', serverUrl);
    await prefs.setInt('userId', odooSession.userId);
    await prefs.setBool('isStockUser', isStockUser);
    // The rest of the Odoo session (partner, company, name, language,
    // timezone...), so a restart restores the real values instead of
    // placeholders. The id stays out: it lives in secure storage.
    await prefs.setString(
      odooSessionPrefKey,
      jsonEncode(odooSession.toJson()..remove('id')),
    );
    // `version.toString()` on a null version persisted the literal string
    // "null", which every later read then tried to parse a major version
    // out of — landing on 0 and, downstream, on the wrong `has_group`
    // call shape for Odoo 18+. Store nothing rather than "null" so an
    // unknown version stays recognisably unknown.
    if (version != null && version!.isNotEmpty && version != 'null') {
      await prefs.setString('version', version!);
    } else {
      await prefs.remove('version');
    }



    if (expiresAt != null) {
      await prefs.setString('expiresAt', expiresAt!.toIso8601String());
    } else {
      await prefs.remove('expiresAt');
    }

    if (selectedCompanyId != null) {
      await prefs.setInt('selected_company_id', selectedCompanyId!);
    } else {
      await prefs.remove('selected_company_id');
    }

    await prefs.setStringList(
      'selected_allowed_company_ids',
      allowedCompanyIds.map((e) => e.toString()).toList(),
    );
    await prefs.setBool('isLoggedIn', true);

    // The password goes to secure storage under a key scoped to server,
    // database and user, so another account with the same login elsewhere
    // can't overwrite it or be sent it.
    if (password.isNotEmpty) {
      final storage = SecureStorageService.instance;
      await storage.storePassword(
        SecureStorageService.passwordKey(serverUrl, database, userId),
        password,
      );
      // Older versions also kept it under user-id / login-only keys.
      for (final key in SecureStorageService.legacyPasswordKeys(
        database: database,
        userId: userId,
        login: userLogin,
      ).where((k) => k.startsWith('session_password_'))) {
        await storage.deletePassword(key);
      }
    }
  }

  /// Restores the saved session, or returns null when nobody is logged in or any required value
  /// is missing. A missing password doesn't block the restore (see [_readPassword]).
  ///
  /// Only the identifying fields are restored; the rest of the [OdooSession] is filled with
  /// placeholders until the session is refreshed against the server.
  static Future<AppSessionData?> fromPrefs() async {

    try {
      final prefs = await SharedPreferences.getInstance();
      final isLoggedIn = prefs.getBool('isLoggedIn') ?? false;
      if (!isLoggedIn) return null;

      final storage = SecureStorageService.instance;
      var sessionId = await storage.readSessionId();
      // Older versions kept it in shared preferences: move it across once,
      // removing the plain copy only after it is confirmed in secure storage.
      final legacySessionId = prefs.getString('sessionId');
      if (legacySessionId != null && legacySessionId.isNotEmpty) {
        sessionId ??= legacySessionId;
        if (await storage.writeVerified(
          SecureStorageService.currentSessionIdKey,
          sessionId,
        )) {
          await prefs.remove('sessionId');
        }
      }
      final userLogin = prefs.getString('userLogin');
      final database = prefs.getString('database');
      String? serverUrl = prefs.getString('serverUrl');
      final userId = prefs.getInt('userId');
      final isStockUser = prefs.getBool('isStockUser') ?? false;
      final version = prefs.getString('version')??"";
      if (sessionId == null ||
          userLogin == null ||
          database == null ||
          serverUrl == null ||
          userId == null) {
        return null;
      }

      serverUrl = normalizeServerUrl(serverUrl);

      // The password is only needed to sign in again silently once the
      // session expires; the session id alone restores the session. Without
      // a password the user is asked to log in again when it expires.
      final password = await _readPassword(
        serverUrl,
        database,
        userId,
        userLogin,
      );

      DateTime? expiresAt;
      final expiresAtStr = prefs.getString('expiresAt');
      if (expiresAtStr != null && expiresAtStr.isNotEmpty) {
        try {
          expiresAt = DateTime.parse(expiresAtStr);
        } catch (_) {}
      }

      int? companyId;
      if (prefs.containsKey('selected_company_id')) {
        companyId = prefs.getInt('selected_company_id');
      }

      final allowedRaw =
          prefs.getStringList('selected_allowed_company_ids') ?? const [];
      final allowed = allowedRaw
          .map((e) => int.tryParse(e) ?? -1)
          .where((e) => e > 0)
          .toList();

      final odooSession = _restoreOdooSession(
            prefs.getString(odooSessionPrefKey),
            sessionId,
          ) ??
          // Saved by a version that did not keep the full session: rebuild
          // it from the identifying fields until the next save.
          OdooSession(
            id: sessionId,
            userId: userId,
            partnerId: 0,
            companyId: companyId ?? 0,
            allowedCompanies: [],
            userLogin: userLogin,
            userName: '',
            userLang: 'en_US',
            userTz: 'UTC',
            isSystem: false,
            dbName: database,
            serverVersion: version,
          );

      return AppSessionData(
          odooSession: odooSession,
          password: password,
          serverUrl: serverUrl,
          database: database,
          expiresAt: expiresAt,
          selectedCompanyId: companyId,
          allowedCompanyIds: allowed,
          isStockUser: isStockUser,
          version: version
      );
    } catch (_) {
      return null;
    }
  }

  /// Reads the saved password of the account, or '' when none is stored.
  ///
  /// A password saved by an older version under the user-id key (or, failing
  /// that, the login key) is moved to the scoped
  /// [SecureStorageService.passwordKey]; the old keys are deleted once the
  /// move is confirmed.
  static Future<String> _readPassword(
    String serverUrl,
    String database,
    int userId,
    String userLogin,
  ) async {
    final storage = SecureStorageService.instance;
    final key = SecureStorageService.passwordKey(serverUrl, database, userId);
    final current = await storage.getPassword(key);
    if (current != null && current.isNotEmpty) return current;

    final legacyKeys = [
      'session_password_$userId',
      'session_password_username_$userLogin',
    ];
    for (final legacyKey in legacyKeys) {
      final legacy = await storage.getPassword(legacyKey);
      if (legacy == null || legacy.isEmpty) continue;
      if (await storage.writeVerified(key, legacy)) {
        for (final k in legacyKeys) {
          await storage.deletePassword(k);
        }
      }
      return legacy;
    }
    return '';
  }

  /// Rebuilds the saved [OdooSession] from its JSON ([raw]) and [sessionId],
  /// or returns null when nothing usable was saved.
  static OdooSession? _restoreOdooSession(String? raw, String sessionId) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return OdooSession.fromJson(json..['id'] = sessionId);
    } catch (_) {
      return null;
    }
  }
}
