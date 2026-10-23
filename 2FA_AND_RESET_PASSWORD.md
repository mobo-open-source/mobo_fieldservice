# 2FA (TOTP) and Reset Password — Implementation Notes

This document explains how Two-Factor Authentication and the "Forgot Password"
flow actually work in the mobo_fieldservice app. Both features work by
driving Odoo's own web endpoints rather than by re-implementing auth logic
natively, so the flow is a bit different from a typical mobile-native
OTP/reset screen. Read this before touching either flow.

## At a glance

| | 2FA (TOTP) | Reset Password |
|---|---|---|
| Entry point | Automatic, after a login attempt Odoo flags as needing a second factor | "Forgot Password?" link on the sign-in screen |
| Verified by | Odoo's own `/web/login/totp` page, driven through a hidden WebView | Odoo's web-based reset endpoints, called over plain HTTP |
| App makes an RPC call to verify? | No — the app never sees the TOTP secret or does the RFC 6238 math itself | No — no `res.users` RPC method is called |
| Result | A real Odoo session (cookie + `get_session_info`) saved locally | An email sent by Odoo; the user finishes the reset in their email/browser |

Both flows deliberately avoid re-implementing anything Odoo already does
server-side — they detect Odoo's own screens/responses and either drive them
programmatically (2FA) or call the same HTTP endpoints a browser would
(reset password).

---

## 1. Two-Factor Authentication (TOTP)

### 1.1 How the app knows 2FA is needed

The app does **not** compute TOTP codes itself and has no shared secret. It
detects Odoo's own 2FA challenge from the shape of the login response.

Normally `POST /web/session/authenticate` returns a `uid` on success. When a
user has 2FA enabled, Odoo instead returns a *successful* JSON-RPC response
whose `result.uid` is `null` — i.e. the password was accepted but the login
isn't finished yet. The app checks for exactly that shape in
`OdooSessionManager._authenticateDetectingMfa`
(`lib/core/services/odoo_session_manager.dart:375-423`):

```dart
final decoded = jsonDecode(response.body) as Map<String, dynamic>;
if (decoded['error'] != null) {
  throw OdooException(decoded['error']);
}
final result = decoded['result'];
if (result is! Map || result['uid'] == null) {
  throw MfaRequiredException();
}
```

`MfaRequiredException` (same file, `odoo_session_manager.dart:28`) exists
specifically to name this Odoo behavior, instead of pattern-matching on an
error string.

This call is used instead of the `odoo_rpc` package's own
`OdooClient.authenticate()`, because that method throws an unhelpful generic
`TypeError` when it receives this same "successful but no uid" response — it
isn't written to expect a 2FA-pending login.

**Propagation to the screen:**

```
OdooSessionManager.loginAndSaveSession()   → returns LoginStatus.twoFactorEnabled
        ↓
LoginProvider.login()                      → returns LoginResult.twoFactorRequired
        ↓
CredentialsScreen._handleSubmit()          → Navigator.push(TotpPage(...))
```

The same `MfaRequiredException` is also caught on the "Add Account" path and
inside `OdooSessionManager.checkUserAccess`, so switching/adding accounts
lands on the same `TotpPage` if that account needs 2FA too.

### 1.2 The OTP screen itself

`lib/features/login/pages/otp_page.dart` (`TotpPage`) is **not a native
6-digit-box screen**. Under the hood it's a hidden `InAppWebView`
(`Opacity: 0.0`) loading Odoo's real `/web/login` page, with a native overlay
on top showing:

- A header (lock icon, title, instructions, server URL).
- A single text field for the 6-digit code (numeric keyboard).
- An inline animated error banner.
- An "Authenticate" button with a loading state.
- A full-screen loading spinner while the underlying WebView is still
  loading.

There's no resend button and no visible countdown/expiry timer — the user
just retries if a code fails or expires.

### 1.3 How the code is actually verified

Verification happens **inside Odoo itself**, driven by the WebView:

1. The hidden WebView's `onLoadStop` callback watches the URL it lands on
   and reacts accordingly (`otp_page.dart:124-166`):
   - `/web/database/selector` → picks the right database.
   - `/web/login` (credentials not yet injected) → injects username/password
     via `evaluateJavascript` and submits Odoo's login form.
   - `/web/login/totp` (or a URL containing `totp_token`) → this is Odoo's
     TOTP challenge page; the loading overlay is hidden and the code field
     is focused.
   - Any other URL that no longer contains `login` → treated as "past 2FA".

2. Submitting the code (`_submitTotp`, `otp_page.dart:226-308`) validates
   it's exactly 6 digits, then injects it into **Odoo's own TOTP form** and
   submits that form via JS:

   ```dart
   await _webController!.evaluateJavascript(source: """
     (function() {
       const input = document.querySelector(
         'input[name="totp_token"], input[autocomplete="one-time-code"]'
       );
       if (!input) return 'input_not_found';
       input.value = '$totp';
       input.dispatchEvent(new Event('input', { bubbles: true }));
       const trust = document.querySelector('input[name="trust_device"]');
       if (trust && !trust.checked) trust.click();
       const form = input.closest('form');
       if (form) form.submit();
       return 'submitted';
     })();
   """);
   ```

3. The app then waits (12s timeout) for the WebView to navigate to a
   non-`login` URL, which only happens if Odoo's server accepted the code.
   No RPC method name is ever called for the actual verification — Odoo
   validates the TOTP server-side when the HTML form posts to
   `/web/login/totp`, and the app just watches for the resulting redirect.

4. Once past the gate, `_saveSessionData` (`otp_page.dart:346-387`) reads
   the `session_id` cookie from the WebView's `CookieManager` and calls
   Odoo's `/web/session/get_session_info` directly over raw HTTP (not via
   `OdooClient`) to fetch full session details, then persists them (session
   id, username, server URL, database) and hands off to
   `LoginProvider.onLoginSuccessFromSession` →
   `OdooSessionManager.saveSessionFromExistingSession` for real session
   storage.

### 1.4 Success / failure

- **Success** → `Navigator.pushReplacement` straight to `AppEntry`.
- **Failure paths**, each with a specific message:
  - Code isn't 6 digits → `"Please enter a valid 6-digit code"` (no network
    call made at all).
  - 12s timeout waiting for the post-submit redirect →
    `"Invalid code or authentication failed"`.
  - Any other exception during submit → generic `"Authentication failed.
    Please try again."`.
  - Missing session cookie after a redirect → `Exception('Session cookie
    missing')`, caught by the same handler.
- The "verifying" spinner state is always reset in a `finally` block so the
  button never gets stuck.

### 1.5 Key files

| File | What's there |
|---|---|
| `lib/core/services/odoo_session_manager.dart` | `MfaRequiredException`, `LoginStatus.twoFactorEnabled`, `_authenticateDetectingMfa` (detection), `loginAndSaveSession`, `saveSessionFromExistingSession` (persists the session after WebView success), `checkUserAccess` (also detects MFA on add/switch account) |
| `lib/features/login/providers/login_provider.dart` | `login()` (normal sign-in), `onLoginSuccessFromSession` (finalizes session after TOTP success) |
| `lib/features/login/pages/credentials_screen.dart` | Navigates to `TotpPage` on `LoginResult.twoFactorRequired`, both on normal login and "Add Account" |
| `lib/features/login/pages/otp_page.dart` | `TotpPage` — the hidden WebView + overlay UI + verification logic |
| `lib/features/login/pages/login_layout.dart` | Shared `LoginTextField`/`LoginButton`/`LoginErrorDisplay` widgets reused by this screen |

---

## 2. Reset Password

### 2.1 How it starts

A single **"Forgot Password?"** button on the sign-in screen
(`lib/features/login/pages/credentials_screen.dart`) pushes
`ResetPasswordScreen`, carrying over whatever server URL/database the user
already had entered:

```dart
TextButton(
  onPressed: () {
    Navigator.push(context, dynamicRoute(context,
      ResetPasswordScreen(url: widget.url, database: widget.database),
    ));
  },
  child: Text('Forgot Password?'),
)
```

There's also a named route (`AppRoutes.resetPassword`, `/reset_password`)
registered in `route_generator.dart`, but nothing currently navigates
through it — the button above is the only live entry point.

### 2.2 The screen itself

`lib/features/login/pages/reset_password_screen.dart` (`ResetPasswordScreen`)
is a **single-step, email-only** flow — there's no in-app OTP/token field
and no "new password" field. The actual password change happens later,
outside the app, via the email Odoo sends.

- Header (lock icon, title, instructions, server URL if known).
- One email field, validated client-side (non-empty + basic email shape).
- Inline animated error banner (same visual pattern as the OTP screen).
- "Send" button with a loading state.
- On success, the form is replaced by an animated "Email Sent!" card and a
  "Back to Login" button that simply pops back to the sign-in screen.
- The screen can't be dismissed mid-request (`PopScope(canPop: !_isLoading)`).

### 2.3 How the reset email is actually triggered

There is **no `res.users`/`callKw` RPC method involved**. The whole thing
lives in `lib/core/services/reset_password_service.dart` and works by
calling Odoo's own web (HTML) endpoints with the `http` package, the same
way a browser would:

1. `_tryWebInterfaceReset()` is tried first:
   - `GET /web/login?...` to bootstrap a session cookie.
   - `GET /web/reset_password?...` to load Odoo's actual reset-password
     HTML form.
   - Scrapes the CSRF token and other hidden form fields out of that HTML,
     then:
     ```dart
     final postResponse = await http.post(
       Uri.parse('$resetUrl?redirect=/web/login$dbQuery'),
       headers: postHeaders, // csrf-derived cookies, Origin, Referer
       body: Uri(queryParameters: formData).query, // login, db, csrf_token, redirect
     ).timeout(const Duration(seconds: 30));
     ```
     A redirect (302/303) or a 200 response containing a success phrase is
     treated as "email sent".

2. If that's inconclusive, it falls back to probing a short list of other
   candidate endpoints (`/auth_signup/reset_password`, `/web/signup`,
   `/web/database/reset_password`, `/auth_signup/signup`), GET-ing each with
   a mobile user-agent to find a working HTML form, then POSTing scraped
   data to whichever one responds.

3. If still inconclusive, it tries one **JSON-RPC-shaped** call directly
   against `/auth_signup/signup`:
   ```dart
   final signupBody = {
     'jsonrpc': '2.0', 'method': 'call',
     'params': {
       'dbname': database, 'login': login, 'name': login,
       'password': '', 'confirm_password': '',
       'redirect': '/web', 'token': '', 'type': 'reset',
     },
     'id': DateTime.now().millisecondsSinceEpoch,
   };
   ```

4. If a reCAPTCHA is detected in any response HTML, the service gives up on
   automating the request and returns `{'success': false, 'requiresWebView':
   true, 'webViewUrl': ...}` instead, signalling that a real browser/WebView
   would be needed. **Note:** `ResetPasswordScreen` currently doesn't act on
   `requiresWebView` — it just does a light haptic tap and shows nothing,
   so this path is a known incomplete spot worth fixing if you're touching
   this flow.

### 2.4 Success / failure detection

Since these are plain HTML endpoints, not RPC calls, success/failure is
detected by matching phrases in the response body:

- Success phrases: `"password reset"`, `"email sent"`, `"check your
  email"`, `"reset link"`, `"instructions sent"`, `"email has been sent"`.
- Error phrases: `"user not found"`, `"invalid email"`, `"error"`, `"not
  found"`, `"invalid user"`.

The result is always a `Map<String, dynamic>` with `success`, `message`, and
optionally `requiresWebView`/`webViewUrl`. On success the screen shows the
"Email Sent!" card; on failure it shows `message` inline and lets the user
retry. There is no in-app step after this — the user finishes the reset by
following the link in the email Odoo sends.

### 2.5 Key files

| File | What's there |
|---|---|
| `lib/core/services/reset_password_service.dart` | All reset logic: `sendResetPasswordEmail` (orchestration), `_tryWebInterfaceReset`, `_tryDirectApiReset`, success/error string detection, reCAPTCHA detection |
| `lib/features/login/pages/reset_password_screen.dart` | `ResetPasswordScreen` — email form, success card, error handling |
| `lib/features/login/pages/credentials_screen.dart` | "Forgot Password?" entry point |
| `lib/core/routing/route_generator.dart` / `app_routes.dart` | Named route for this screen (currently unused in practice) |

---

## 3. Shared pieces between both flows

- **`lib/core/services/odoo_session_manager.dart`** is the central session
  manager both flows eventually touch — 2FA directly (MFA detection +
  session persistence after WebView success), reset password indirectly
  (the user re-enters the app through the normal login path once their
  password is changed).
- **`lib/features/login/pages/login_layout.dart`** supplies the shared
  `LoginTextField`/`LoginButton`/`LoginErrorDisplay` widgets both `otp_page.dart`
  and `reset_password_screen.dart` use, so they look consistent with the
  main sign-in screen.
- Neither flow uses a shared error-mapper — each has its own local
  success/failure detection (`MfaRequiredException`/timeout for 2FA,
  string-matching for reset password). If you're adding a third auth-adjacent
  flow, that inconsistency is worth resolving rather than adding a fourth
  ad hoc approach.
- Both flows deliberately talk to Odoo's **web** endpoints instead of its
  JSON-RPC model API (`callKw`), because neither 2FA verification nor
  password-reset email dispatch has a standard model-level RPC method in
  stock Odoo — they're implemented as Werkzeug HTTP controllers meant for a
  browser, so the app meets them halfway (a real WebView for 2FA, browser-
  shaped HTTP requests for password reset) rather than trying to reimplement
  server-side auth logic natively.
