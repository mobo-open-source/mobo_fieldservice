import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../core/services/database_expiry_service.dart';
import '../../../core/services/odoo_http_client.dart';
import 'odoo_server_database.dart';

/// Outcome of a two-factor verification attempt.
class TotpVerifyResult {
  /// True only when Odoo finalized the session (MFA passed server-side).
  final bool success;

  /// The *rotated* session id. Odoo calls `Session.finalize()` on a
  /// successful code, which sets `should_rotate = True`, so the session id
  /// after 2FA is NOT the same one the password step handed us — this is
  /// the one that must be persisted and used for all later RPC calls.
  final String? sessionId;

  /// `/web/session/get_session_info` payload for the finalized session,
  /// ready to hand to `LoginProvider.onLoginSuccessFromSession`.
  final Map<String, dynamic>? sessionInfo;

  /// Odoo's own rendered rejection text when it refuses the code (wrong
  /// code, expired/rate-limited, bad format), or our own message for
  /// transport-level problems.
  final String? errorMessage;

  /// True when Odoo actively rejected the code (so the user should retry
  /// with a fresh code), as opposed to a network/parse failure.
  final bool codeRejected;

  /// Private generic constructor; use [TotpVerifyResult.ok], [TotpVerifyResult.rejected] or [TotpVerifyResult.failed].
  const TotpVerifyResult._({
    required this.success,
    this.sessionId,
    this.sessionInfo,
    this.errorMessage,
    this.codeRejected = false,
  });

  /// Creates a successful result carrying the rotated [sessionId] and its [sessionInfo].
  factory TotpVerifyResult.ok({
    required String sessionId,
    required Map<String, dynamic> sessionInfo,
  }) =>
      TotpVerifyResult._(
        success: true,
        sessionId: sessionId,
        sessionInfo: sessionInfo,
      );

  /// Creates a failure result for a code Odoo actively refused, so the user can retry.
  factory TotpVerifyResult.rejected(String message) => TotpVerifyResult._(
        success: false,
        errorMessage: message,
        codeRejected: true,
      );

  /// Creates a failure result for transport, parsing or expired-session problems (not a wrong code).
  factory TotpVerifyResult.failed(String message) => TotpVerifyResult._(
        success: false,
        errorMessage: message,
      );
}

/// Drives Odoo's two-factor (TOTP) login entirely over HTTP, with no
/// embedded browser.
///
/// ## Why this is version-stable across Odoo 17, 18 and 19
///
/// Verified directly against the Odoo sources for all three versions
/// (`addons/auth_totp/controllers/home.py` and
/// `addons/auth_totp/views/templates.xml`): the route, its accepted
/// methods, and every form field name are **identical** in 17, 18 and 19.
///
///   @http.route('/web/login/totp', type='http', auth='public',
///               methods=['GET', 'POST'], ...)
///
/// It reads `totp_token` for the code and an optional `remember` for the
/// trusted-device cookie (`td_id`), renders errors into a
/// `<p class="alert alert-danger">`, and on success calls
/// `request.session.finalize(...)` then redirects. Only the *internal*
/// credential check differs (19 routes it through `_check_credentials`,
/// 17/18 call `_totp_check` directly) — which never reaches the wire.
///
/// `/web/session/authenticate` is likewise stable: 17/18 declare it
/// `type='json'` and 19 `type='jsonrpc'`, but 19's `JsonRPCDispatcher`
/// speaks the same JSON-RPC-2-over-HTTP envelope, and all three accept the
/// same by-name params (`db`, `login`, `password`). Importantly, all three
/// return `{'uid': None}` — rather than raising — when the account has 2FA
/// enabled, while still storing `pre_uid` on the session and handing back
/// a `session_id` cookie. That MFA-pending cookie is the handle this whole
/// flow is built on.
///
/// This replaces an earlier hidden-WebView implementation that typed into
/// Odoo's real login pages with injected JavaScript. That approach had to
/// guess at page state from navigation events and DOM selectors, so it
/// broke on anything that changed page timing or markup — client-side
/// (OWL) form hydration, Odoo 19 rendering multiple 2FA methods, a
/// redirect that didn't emit a fresh navigation event, tunnel
/// interstitials, and a cookie jar it didn't control.
class OdooTotpService {
  /// HTTP client used for every request; closed by [dispose].
  final http.Client _client;

  /// Creates the service, optionally with an injected [client] (useful for tests).
  OdooTotpService({http.Client? client}) : _client = client ?? OdooHttpClient();

  /// Closes the underlying HTTP client.
  void dispose() => _client.close();

  /// Trims whitespace and trailing slashes from [serverUrl] so paths can be appended safely.
  static String _base(String serverUrl) {
    var url = serverUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  /// Pulls `session_id` out of a response's Set-Cookie header(s).
  ///
  /// `package:http` collapses repeated headers into one comma-joined
  /// string, and cookie attributes legitimately contain commas
  /// (`Expires=Wed, 21 Oct ...`), so splitting on commas is unsafe —
  /// match the cookie by name instead.
  static String? _sessionIdFrom(http.BaseResponse response) {
    final raw = response.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return null;
    final match = RegExp(r'session_id=([^;,\s]+)').firstMatch(raw);
    final value = match?.group(1);
    if (value == null || value.isEmpty) return null;
    return value;
  }

  /// Odoo renders the CSRF token as
  /// `<input type="hidden" name="csrf_token" value="..."/>`. Locate that
  /// specific tag first, then read its `value`, so attribute order can't
  /// break the match.
  static String? _csrfTokenFrom(String html) {
    final tag = RegExp(
      r'<input[^>]*name="csrf_token"[^>]*>',
      caseSensitive: false,
    ).firstMatch(html)?.group(0);
    if (tag == null) return null;
    return RegExp(r'value="([^"]*)"').firstMatch(tag)?.group(1);
  }

  /// Reads Odoo's own rejection text out of the re-rendered form, so the
  /// user sees the real reason (wrong code vs. rate-limited vs. bad
  /// format) instead of one guessed message.
  static String? _errorFrom(String html) {
    final match = RegExp(
      r'alert-danger[^>]*>(.*?)</p>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(html);
    final inner = match?.group(1);
    if (inner == null) return null;
    final text = inner.replaceAll(RegExp(r'<[^>]*>'), '').trim();
    return text.isEmpty ? null : text;
  }

  /// Binds a fresh session to [database] the same way a browser does.
  ///
  /// This matters on multi-database servers. Odoo resolves a request's
  /// database from `session.db`, falling back to auto-detection only when
  /// the server hosts exactly one database — it does *not* read a `?db=`
  /// query parameter during dispatch. And on the 2FA path, nothing sets
  /// `session.db`: `Session.authenticate()` only assigns it inside
  /// `finalize()` (never called while MFA is pending), and
  /// `/web/session/authenticate` returns `{'uid': None}` before reaching
  /// its own `request.session.db = db` line.
  ///
  /// Odoo's browser flow works because `/web/login` calls `ensure_db()`,
  /// which reads the `db` param, stores it on the session and re-issues the
  /// cookie. Doing the same GET here gives the session an explicit database
  /// before the password step, so the later `/web/login/totp` requests
  /// dispatch against the right one. Returns null if the server didn't hand
  /// out a cookie, in which case the caller simply proceeds without one
  /// (which still works on single-database servers).
  Future<String?> _primeSessionDatabase({
    required String base,
    required String database,
  }) async {
    try {
      final uri = Uri.parse('$base/web/login?db=$database');
      final request = http.Request('GET', uri)
        // ensure_db() answers with a redirect that carries the new
        // session cookie; following it would hide that response's headers.
        ..followRedirects = false
        ..headers.addAll(const {'ngrok-skip-browser-warning': 'true'});
      final response =
          await http.Response.fromStream(await _client.send(request));
      return _sessionIdFrom(response);
    } catch (_) {
      return null;
    }
  }

  /// Step 1 — password step. Establishes the MFA-pending session and
  /// returns its `session_id`, or null if the server never handed one out.
  ///
  /// A 2FA-enabled account yields `result.uid == null` here by design (see
  /// the class docs); that is the expected, successful outcome for this
  /// step, not an error.
  Future<String?> startMfaSession({
    required String serverUrl,
    required String database,
    required String username,
    required String password,
  }) async {
    // No name: the server picks its own database, and only Odoo's login form
    // signs in without one.
    if (database.isEmpty) {
      return OdooServerDatabase.startTwoFactorSession(
        serverUrl: serverUrl,
        login: username,
        password: password,
        client: _client,
      );
    }
    final base = _base(serverUrl);
    final primedSessionId =
        await _primeSessionDatabase(base: base, database: database);

    final uri = Uri.parse('$base/web/session/authenticate');
    final response = await _client.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        // Inert against normal Odoo hosts; skips the interstitial an
        // ngrok tunnel would otherwise serve in place of Odoo's response
        // when the server URL points at a dev tunnel.
        'ngrok-skip-browser-warning': 'true',
        if (primedSessionId != null) 'Cookie': 'session_id=$primedSessionId',
      },
      body: jsonEncode({
        'jsonrpc': '2.0',
        'method': 'call',
        'params': {
          'db': database,
          'login': username,
          'password': password,
        },
      }),
    );

    // A truly expired database rejects this step outright with a JSON-RPC
    // error (no session cookie at all) -- checked before falling through
    // to the cookie-missing log below, so callers can show the real
    // reason instead of a generic "could not reach the server".
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['error'] != null) {
        final err = decoded['error'];
        final data = err is Map ? err['data'] : null;
        final msg = (data is Map ? data['message'] : null)?.toString() ??
            (err is Map ? err['message'] : null)?.toString() ??
            '';
        if (DatabaseExpiryService.looksLikeExpiryError(msg)) {
          throw const DatabaseExpiredException();
        }
      }
    } on DatabaseExpiredException {
      rethrow;
    } catch (_) {
      // Not JSON, or no usable error shape -- fall through to the normal
      // cookie-based outcome below.
    }

    // Prefer whatever cookie this response carries, since storing
    // `pre_uid` marks the session dirty and Odoo re-issues it; fall back to
    // the primed one when the response repeats no cookie.
    final sessionId = _sessionIdFrom(response) ?? primedSessionId;
    return sessionId;
  }

  /// GETs `/web/login/totp` and scrapes its CSRF token. Null when the form
  /// wasn't rendered (a redirect, an error page, or unparseable markup).
  Future<String?> _fetchCsrfToken({
    required Uri totpUri,
    required String cookieHeader,
  }) async {
    try {
      final request = http.Request('GET', totpUri)
        ..followRedirects = false
        ..headers.addAll({
          'Cookie': cookieHeader,
          'ngrok-skip-browser-warning': 'true',
        });
      final response =
          await http.Response.fromStream(await _client.send(request));
      if (response.statusCode >= 300) return null;
      return _csrfTokenFrom(response.body);
    } catch (_) {
      return null;
    }
  }

  /// POSTs the code the same way Odoo's own form does. Null on a transport
  /// failure (as opposed to any HTTP response, which is returned as-is).
  Future<http.Response?> _postCode({
    required Uri totpUri,
    required String cookieHeader,
    required String csrfToken,
    required String code,
    required bool rememberDevice,
  }) async {
    try {
      final request = http.Request('POST', totpUri)
        // Success is a 303 to the authenticated landing page, and that
        // response carries the rotated session cookie — following it
        // silently would discard it, so handle the redirect ourselves.
        ..followRedirects = false
        ..headers.addAll({
          'Cookie': cookieHeader,
          'ngrok-skip-browser-warning': 'true',
        })
        ..bodyFields = {
          'csrf_token': csrfToken,
          'totp_token': code,
          if (rememberDevice) 'remember': '1',
          'redirect': '',
        };
      return await http.Response.fromStream(await _client.send(request));
    } catch (_) {
      return null;
    }
  }

  /// Returns session_info when [sessionId] is a fully logged-in session,
  /// or null otherwise (including when Odoo rejects the call because the
  /// session is still MFA-pending — `get_session_info` is an `auth='user'`
  /// route, so a pending session errors there rather than answering).
  Future<Map<String, dynamic>?> _sessionInfoIfAuthenticated({
    required String serverUrl,
    required String sessionId,
  }) async {
    try {
      final info = await fetchSessionInfo(
        serverUrl: serverUrl,
        sessionId: sessionId,
      );
      final uid = info['uid'];
      if (uid == null || uid == false) return null;
      return info;
    } catch (_) {
      return null;
    }
  }

  /// Steps 2 & 3 — fetch a CSRF token bound to [sessionId], then post the
  /// code to `/web/login/totp` exactly as Odoo's own form does.
  Future<TotpVerifyResult> verifyCode({
    required String serverUrl,
    required String database,
    required String sessionId,
    required String code,
    bool rememberDevice = false,
  }) async {
    final base = _base(serverUrl);
    final totpUri = Uri.parse('$base/web/login/totp');
    final cookieHeader = 'session_id=$sessionId';

    // ── Step 2: GET the form for a CSRF token tied to this session ──────
    // Odoo derives the token from the session id, so it has to come from a
    // request made on *this* session.
    String? csrfToken = await _fetchCsrfToken(
      totpUri: totpUri,
      cookieHeader: cookieHeader,
    );
    if (csrfToken == null) {
      // The form wasn't rendered. Usually the session lost its `pre_uid`
      // (expired, or the password step never landed) and Odoo redirected
      // to /web/login. But a GET can also redirect because the session is
      // *already* finalized, so confirm against Odoo before blaming the
      // user's session.
      final recovered = await _sessionInfoIfAuthenticated(
        serverUrl: serverUrl,
        sessionId: sessionId,
      );
      if (recovered != null) {
        return TotpVerifyResult.ok(
          sessionId: sessionId,
          sessionInfo: recovered,
        );
      }
      return TotpVerifyResult.failed(
        'Your login session expired before the code could be verified. '
        'Please sign in again.',
      );
    }

    // ── Step 3: POST the code ───────────────────────────────────────────
    var postResponse = await _postCode(
      totpUri: totpUri,
      cookieHeader: cookieHeader,
      csrfToken: csrfToken,
      code: code,
      rememberDevice: rememberDevice,
    );

    // A rejected CSRF token comes back as 400 "Session expired (invalid
    // CSRF token)" — which is not a wrong code, and would be badly
    // misreported as one. Re-scrape a token and give it exactly one more
    // go before surfacing anything.
    if (postResponse != null && postResponse.statusCode == 400) {
      csrfToken = await _fetchCsrfToken(
        totpUri: totpUri,
        cookieHeader: cookieHeader,
      );
      if (csrfToken != null) {
        postResponse = await _postCode(
          totpUri: totpUri,
          cookieHeader: cookieHeader,
          csrfToken: csrfToken,
          code: code,
          rememberDevice: rememberDevice,
        );
      }
    }

    if (postResponse == null) {
      return TotpVerifyResult.failed(
        'Could not reach the server. Please check your connection and try again.',
      );
    }

    final status = postResponse.statusCode;
    final isRedirect = status >= 300 && status < 400;

    if (!isRedirect) {
      if (status == 400) {
        return TotpVerifyResult.failed(
          'The login session expired before the code could be verified. '
          'Please sign in again.',
        );
      }
      // Odoo re-rendered the form, which it only does when it refused the
      // code (wrong/expired code, bad format, or the per-user verification
      // rate limit). Surface its own wording.
      final odooError = _errorFrom(postResponse.body);
      return TotpVerifyResult.rejected(
        odooError ?? 'Invalid authentication code. Please try again.',
      );
    }

    // Redirected — but a redirect *back to the login page* means the
    // session was lost rather than verified, so don't read that as
    // success. The success target itself is version-dependent ("/web" on
    // 17, "/odoo" on 18/19, "/web/login_successful" for portal users), so
    // check what it isn't rather than matching an exact path.
    //
    // Must compare the path exactly (not `.contains('/web/login')`):
    // portal users' own success redirect, "/web/login_successful", starts
    // with that same substring, so a `.contains` check here flagged a
    // portal user's successful verification as a lost session every time.
    // `Uri(...).path` also strips off any query string (e.g.
    // "/web/login?db=...") before the comparison, which a plain
    // `startsWith('/web/login')` wouldn't — and wouldn't be enough on its
    // own either, since that still matches "/web/login_successful".
    final location = postResponse.headers['location'] ?? '';
    final locationPath = Uri.tryParse(location)?.path ?? location;
    if (locationPath == '/web/login' || locationPath == '/web/login/') {
      return TotpVerifyResult.failed(
        'Your login session expired before the code could be verified. '
        'Please sign in again.',
      );
    }

    // Success. `finalize()` rotated the session, so prefer the new cookie
    // and only fall back to the pre-MFA one if the server didn't send one.
    final finalSessionId = _sessionIdFrom(postResponse) ?? sessionId;

    // ── Step 4: confirm with Odoo that the session is really logged in ──
    // `uid` is only a real user id once MFA has actually passed
    // server-side, which makes it the authoritative success signal —
    // unlike the mere presence of a session cookie, which is already true
    // while 2FA is still pending.
    try {
      final sessionInfo = await fetchSessionInfo(
        serverUrl: serverUrl,
        sessionId: finalSessionId,
      );
      final uid = sessionInfo['uid'];
      if (uid == null || uid == false) {
        return TotpVerifyResult.rejected(
          'Invalid authentication code. Please try again.',
        );
      }
      return TotpVerifyResult.ok(
        sessionId: finalSessionId,
        sessionInfo: sessionInfo,
      );
    } catch (_) {
      return TotpVerifyResult.failed(
        'Signed in, but could not load your session. Please try again.',
      );
    }
  }

  /// `/web/session/get_session_info` for [sessionId].
  Future<Map<String, dynamic>> fetchSessionInfo({
    required String serverUrl,
    required String sessionId,
  }) async {
    final uri = Uri.parse('${_base(serverUrl)}/web/session/get_session_info');
    final response = await _client.post(
      uri,
      headers: {
        'Content-Type': 'application/json',
        'Cookie': 'session_id=$sessionId',
        'ngrok-skip-browser-warning': 'true',
      },
      body: jsonEncode({
        'jsonrpc': '2.0',
        'method': 'call',
        'params': const {},
      }),
    );

    final decoded = jsonDecode(response.body);
    final result = decoded is Map ? decoded['result'] : null;
    if (result == null) {
      throw Exception('Failed to fetch session info');
    }
    return Map<String, dynamic>.from(result as Map);
  }
}
