import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_feild_service/features/login/services/odoo_totp_service.dart';

/// Simulates the exact wire behaviour of Odoo's TOTP login, as read from the
/// Odoo 17/18/19 sources:
///
/// * `GET /web/login?db=…` → 303 + `Set-Cookie: session_id=…` (ensure_db)
/// * `POST /web/session/authenticate` → `{"result": {"uid": null}}` for a
///   2FA account, session now holding `pre_uid`
/// * `GET /web/login/totp` → 200 with a `csrf_token` hidden input
/// * `POST /web/login/totp` → 303 + rotated cookie on success, or 200 with
///   `<p class="alert alert-danger">` when the code is refused
/// * `POST /web/session/get_session_info` → `uid` only real once MFA passed
const _correctCode = '123456';
const _pendingSid = 'pending-session-1';
const _rotatedSid = 'rotated-session-2';

/// Odoo's real wording for a refused code.
const _wrongCodeError =
    'Verification failed, please double-check the 6-digit code';

class _FakeOdoo {
  /// Path taken by the successful redirect. Odoo 17 sends `/web`, 18/19
  /// send `/odoo` — both must be read as success.
  final String successLocation;

  /// When true, the first POST of a code answers 400 (invalid CSRF) once,
  /// mirroring Odoo's `BadRequest('Session expired (invalid CSRF token)')`.
  final bool rejectFirstCsrf;

  int authenticateCalls = 0;
  int codePostCalls = 0;
  final List<String> submittedCodes = [];
  final List<String> sessionsUsedForCodePost = [];
  bool _csrfRejected = false;

  _FakeOdoo({this.successLocation = '/odoo', this.rejectFirstCsrf = false});

  http.Client get client => MockClient(_handle);

  static String? _sessionIdOf(http.BaseRequest request) {
    final cookie = request.headers['Cookie'];
    if (cookie == null) return null;
    return RegExp(r'session_id=([^;]+)').firstMatch(cookie)?.group(1);
  }

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;

    // ── ensure_db: hand out a session bound to the database ─────────────
    if (path == '/web/login') {
      return http.Response(
        '',
        303,
        headers: {
          'set-cookie': 'session_id=$_pendingSid; HttpOnly; Path=/',
          'location': '/web/login',
        },
      );
    }

    // ── password step ───────────────────────────────────────────────────
    if (path == '/web/session/authenticate') {
      authenticateCalls++;
      return http.Response(
        jsonEncode({'jsonrpc': '2.0', 'result': {'uid': null}}),
        200,
        headers: {
          'content-type': 'application/json',
          'set-cookie': 'session_id=$_pendingSid; HttpOnly; Path=/',
        },
      );
    }

    if (path == '/web/login/totp') {
      final sid = _sessionIdOf(request);

      // Odoo bails out to /web/login unless the session actually carries
      // `pre_uid`, i.e. unless the password step ran on *this* session.
      if (sid != _pendingSid) {
        return http.Response('', 303, headers: {'location': '/web/login'});
      }

      // GET → render the form with a token bound to this session.
      if (request.method == 'GET') {
        return http.Response(
          '<form method="POST" action="">'
          '<input type="hidden" name="csrf_token" value="csrf-for-$sid"/>'
          '<input id="totp_token" name="totp_token"/>'
          '</form>',
          200,
          headers: {'content-type': 'text/html'},
        );
      }

      // POST → verify the code.
      codePostCalls++;
      sessionsUsedForCodePost.add(sid ?? '<none>');
      final fields = request.bodyFields;
      submittedCodes.add(fields['totp_token'] ?? '');

      if (rejectFirstCsrf && !_csrfRejected) {
        _csrfRejected = true;
        return http.Response(
          'Session expired (invalid CSRF token)',
          400,
        );
      }

      if (fields['csrf_token'] != 'csrf-for-$sid') {
        return http.Response('Session expired (invalid CSRF token)', 400);
      }

      if (fields['totp_token'] != _correctCode) {
        // Odoo re-renders the form; `pre_uid` stays on the session, so the
        // very same session is still good for another attempt.
        return http.Response(
          '<form method="POST" action="">'
          '<input type="hidden" name="csrf_token" value="csrf-for-$sid"/>'
          '<p class="alert alert-danger" role="alert">$_wrongCodeError</p>'
          '</form>',
          200,
          headers: {'content-type': 'text/html'},
        );
      }

      // Success: finalize() rotates the session id.
      return http.Response(
        '',
        303,
        headers: {
          'set-cookie': 'session_id=$_rotatedSid; HttpOnly; Path=/',
          'location': successLocation,
        },
      );
    }

    if (path == '/web/session/get_session_info') {
      final sid = _sessionIdOf(request);
      // `uid` is only a real id once the session has been finalized.
      final uid = sid == _rotatedSid ? 7 : null;
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'result': {
            'uid': uid,
            'db': 'testdb',
            'username': 'demo',
            'user_companies': {
              'current_company': 1,
              'allowed_companies': {
                '1': {'id': 1, 'name': 'Test Co'},
              },
            },
            'user_context': {'lang': 'en_US', 'tz': 'UTC'},
            'server_version': '17.0',
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    return http.Response('not found', 404);
  }
}

void main() {
  group('OdooTotpService', () {
    Future<String?> startSession(OdooTotpService service) => service.startMfaSession(
          serverUrl: 'http://10.0.20.75:8017',
          database: 'testdb',
          username: 'demo',
          password: 'demo',
        );

    Future<TotpVerifyResult> verify(
      OdooTotpService service,
      String sessionId,
      String code,
    ) =>
        service.verifyCode(
          serverUrl: 'http://10.0.20.75:8017',
          database: 'testdb',
          sessionId: sessionId,
          code: code,
        );

    test('a correct code still works after two wrong ones', () async {
      final odoo = _FakeOdoo();
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      expect(sessionId, _pendingSid);

      // Two rejections, each surfacing Odoo's own wording.
      for (var attempt = 1; attempt <= 2; attempt++) {
        final wrong = await verify(service, sessionId!, '000000');
        expect(wrong.success, isFalse, reason: 'attempt $attempt');
        expect(wrong.codeRejected, isTrue,
            reason: 'a refused code must be reported as rejected, so the '
                'page keeps the session for the next try');
        expect(wrong.errorMessage, _wrongCodeError);
      }

      // The right code now goes through on that same pending session.
      final right = await verify(service, sessionId!, _correctCode);
      expect(right.success, isTrue);
      expect(right.sessionId, _rotatedSid,
          reason: 'finalize() rotates the session; the new id must be kept');
      expect(right.sessionInfo?['uid'], 7);

      // The password step ran once for all three attempts.
      expect(odoo.authenticateCalls, 1);
      expect(odoo.codePostCalls, 3);
      expect(odoo.submittedCodes, ['000000', '000000', _correctCode]);
      expect(
        odoo.sessionsUsedForCodePost,
        [_pendingSid, _pendingSid, _pendingSid],
        reason: 'every attempt must reuse the MFA-pending session',
      );
    });

    test('a stale CSRF token is retried instead of blamed on the code',
        () async {
      final odoo = _FakeOdoo(rejectFirstCsrf: true);
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      final result = await verify(service, sessionId!, _correctCode);

      expect(result.success, isTrue,
          reason: 'a 400 CSRF response must be retried with a fresh token, '
              'not reported as a wrong code');
      expect(odoo.codePostCalls, 2);
    });

    test('Odoo 17 redirecting to /web is read as success', () async {
      final odoo = _FakeOdoo(successLocation: '/web');
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      final result = await verify(service, sessionId!, _correctCode);

      expect(result.success, isTrue,
          reason: 'success target differs per version (/web on 17, /odoo on '
              '18 and 19) so it must not be matched literally');
      expect(result.sessionId, _rotatedSid);
    });

    test('a portal user redirecting to /web/login_successful is read as '
        'success, not mistaken for the login page', () async {
      final odoo = _FakeOdoo(successLocation: '/web/login_successful');
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      final result = await verify(service, sessionId!, _correctCode);

      expect(result.success, isTrue,
          reason: '"/web/login_successful" starts with the same substring '
              'as the failure path "/web/login" -- a `.contains` check on '
              'the redirect location would misread this as a lost session '
              'even though it is the correct success target for a portal '
              'user, so the check must compare the exact path instead');
      expect(result.sessionId, _rotatedSid);
    });

    test('a redirect back to the login page is a failure, not a success',
        () async {
      final odoo = _FakeOdoo(successLocation: '/web/login');
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      final result = await verify(service, sessionId!, _correctCode);

      expect(result.success, isFalse,
          reason: 'landing back on /web/login means the session was lost, '
              'which must not be mistaken for a verified login');
      expect(result.codeRejected, isFalse);
    });

    test('a redirect to /web/login with a query string is still a failure',
        () async {
      final odoo = _FakeOdoo(successLocation: '/web/login?db=testdb');
      final service = OdooTotpService(client: odoo.client);

      final sessionId = await startSession(service);
      final result = await verify(service, sessionId!, _correctCode);

      expect(result.success, isFalse,
          reason: 'the query string must be stripped before comparing the '
              'path, so "/web/login?db=testdb" is still read as the login '
              'page rather than an unrecognised success target');
    });

    test('a lost session is reported as such, not as a bad code', () async {
      final odoo = _FakeOdoo();
      final service = OdooTotpService(client: odoo.client);

      // No pending session on the server for this id, so the form GET
      // redirects and no code is ever posted.
      final result = await verify(service, 'bogus-session', _correctCode);

      expect(result.success, isFalse);
      expect(result.codeRejected, isFalse,
          reason: 'the page must drop the session rather than keep retrying '
              'a dead one');
      expect(result.errorMessage, contains('sign in again'));
      expect(odoo.codePostCalls, 0);
    });
  });
}
