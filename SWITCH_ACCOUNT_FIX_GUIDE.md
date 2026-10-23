# Switch Account List & Avatar Image — Fix Guide

This document is a self-contained implementation guide, reverse-engineered
from the working fix already applied in **mobo_fieldservice**. It is meant
to be handed to another mobo app (mobo_employee, mobo_barcode,
mobo_purchase_app, mobo_project_and_timesheet, etc.) with the instruction
**"fix it"** — follow this guide top to bottom, adapting file paths/class
names to that app's structure, then run the verification checklist at the
end.

## Symptom

The "Switch Accounts" list under Profile/Settings is inconsistent:

- The account you're currently logged into sometimes shows up in its own
  list as an "other" account you could switch to.
- A genuinely different, previously-added account sometimes silently
  disappears from the list.
- Switching to "marc demo" (or any non-admin user) sometimes actually logs
  you in as the admin account instead.
- The avatar shown next to an account in the list is sometimes a different
  account's photo, or never loads at all.

## Root Cause

All four symptoms trace back to the same underlying defect: **there is no
single canonical form of a server URL**, and the app has several
independent places that either produce one (login, "Add Account", 2FA /
session-restore) or compare one (the stored-accounts dedupe key, "is this
row the current account?", "remove this row").

Each of those places normalized the URL differently — or not at all:

- Some trimmed whitespace, some didn't.
- Only one stripped a trailing slash.
- None lowercased the host.
- Some added a missing `https://` scheme, some left it bare.

The result: the literal same server, saved via two different screens
(e.g. `https://srv.example.com/` from "Add Account" vs
`https://srv.example.com` from the normal login screen), produced **two
different strings**. Every place that compared accounts by exact string
equality then disagreed about whether two rows were "the same account" —
which is what let the current account appear as an "other" account, or let
a real duplicate silently swallow a different one.

On top of that, three more independent bugs compounded it:

1. **Missing `storeAccount()` calls.** At least one login path (normal
   sign-in) and the "Add Account" path had a call site that looked like it
   stored the new account but didn't — an empty `if` block, or a call using
   the wrong/stale session object. Accounts that were never actually
   persisted obviously can't show up correctly later.
2. **Misaligned dedupe keys.** The "does this account already exist?" check
   inside `storeAccount()` and the separate `_cleanupDuplicateAccounts()`
   sweep used different fields/normalization for what should be the exact
   same identity check, so one could treat two rows as distinct while the
   other merged them (or vice versa).
3. **A dead/wrong pre-filter in the list widget.** Before the real
   `_isCurrentAccount()` check ran, some code excluded rows by comparing
   `account['userId']` to the current session's `userId` alone — with no
   server/database check, and often comparing a `String` to an `int` (which
   is always `false`). Odoo user ids are small per-database integers (the
   first non-admin user is often id `2` on many separately-provisioned
   databases), so two genuinely different accounts on different
   servers/databases can share a numeric id. This pre-filter either did
   nothing (masked by the type mismatch) or wrongly dropped an unrelated
   account that happened to share an id.
4. **Avatar images fetched without authentication and without a stable
   cache key.** The image request was a bare
   `$serverUrl/web/image?model=res.users&id=$userId&field=image_128` with
   no session cookie. Without an explicit cookie, Odoo resolves the image
   request against whatever session the shared HTTP client currently
   happens to be authenticated as — not necessarily this row's account — so
   a row could show a *different* account's photo. The cache key was also a
   fresh per-build timestamp, which defeated caching entirely (and thus
   didn't even reliably show a *stale* photo — it reloaded the wrong one
   every time).

## Fix Overview

1. Add one shared, top-level `normalizeServerUrl()` utility.
2. Call it from **every** place that produces a `serverUrl` destined for
   storage or comparison: normal login, "Add Account", 2FA/session-restore,
   and session-restore-from-prefs.
3. Call it from **every** place that compares a `serverUrl`: the
   stored-accounts dedupe key, "is this the current account?", "remove this
   account".
4. Fill in the missing `storeAccount()` calls so every successful
   authentication actually persists a record.
5. Remove the dead/wrong pre-filter; let the one correct identity check do
   all the work.
6. Scope the avatar image request to the row's own account (session cookie
   + stable cache key).

## Step-by-step Implementation

### 1. Add the shared URL normalizer

Create `lib/core/utils/server_url_utils.dart`:

```dart
/// Canonicalizes a user-typed or persisted Odoo server URL so every code
/// path that produces or compares one (login, "Add Account", account
/// switching, session restore, and the stored-accounts identity checks)
/// agrees on the exact same string for what is semantically the same
/// server.
///
/// Adds `https://` when no scheme is present, lowercases the scheme and
/// host (never the path -- some reverse-proxy setups mount Odoo under a
/// case-sensitive path segment), and strips any trailing slash(es).
String normalizeServerUrl(String url, {String defaultScheme = 'https://'}) {
  var trimmed = url.trim();
  if (trimmed.isEmpty) return trimmed;

  if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
    trimmed = '$defaultScheme$trimmed';
  }

  try {
    final uri = Uri.parse(trimmed);
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return uri
        .replace(scheme: uri.scheme.toLowerCase(), host: uri.host.toLowerCase(), path: path)
        .toString();
  } catch (_) {
    var result = trimmed;
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}
```

Put it in its own file (not as a static method on the session manager) to
avoid a circular import — the session model (`AppSessionData`) typically
needs this too, and the session manager already imports the session model.

Find and replace every inline "trim + add scheme if missing (+ strip
trailing slash)" block across the app with a call to this function. Search
for the tell-tale pattern first:

```
grep -rn "startsWith('http://')" lib/
```

Every hit that feeds into **stored account identity** (not incidental UI
validation like a text field's protocol indicator) should be replaced.
Typical call sites, by class:

- **`OdooSessionManager`** (or equivalent session-manager class): the login
  method, the direct-authenticate method, any "check access before login"
  method, and the "save session from an already-authenticated client"
  method (used by the 2FA/stored-session-restore path — this one is easy to
  miss because it looks like it doesn't need normalization, but it's a
  distinct code path from normal login and must not skip the same
  treatment).
- **`AppSessionData.fromPrefs()`** (or equivalent session-restore-from-disk
  method): normalize the URL read back from `SharedPreferences` the same
  way it was normalized going in.
- **`LoginProvider`** (or equivalent): any local `_normalize()` /
  `_normalizeUrl()` / `getFullUrl()` helpers should delegate to the shared
  function instead of re-implementing it.
- **`CredentialsScreen`** (or equivalent "re-enter password for this
  account" / "add account" screen): any local `_ensureScheme()` helper
  should delegate to the shared function.

### 2. Fix the missing `storeAccount()` calls

Search for `storeAccount(` and confirm every successful-login code path
actually calls it. The classic bug is an `if` block that reads as if it
stores the account but is empty, or calls it with a stale/wrong session
object:

```dart
// BEFORE (bug): looks like it stores the account, but the block is empty.
if (currentSession != null) {
}
```

```dart
// AFTER
if (currentSession != null) {
  await sessionService.storeAccount(
    currentSession,
    currentSession.password,
    markAsCurrent: true,
  );
}
```

Check at minimum:
- The normal sign-in success path (`LoginProvider.login()` or equivalent).
- The "Add Account" success path (`CredentialsScreen._addNewAccount()` /
  `_doAddNewAccount()` or equivalent) — make sure it uses the **corrected**
  session object (the one with company/allowed-companies fixed up), not the
  raw one returned straight from `authenticate()`, and that it also passes
  that same corrected object to `switchToAccount()` right after.

### 3. Align the stored-accounts identity / dedupe key

In the accounts-persistence service (`SessionService` or equivalent),
`storeAccount()`'s "does this account already exist?" check and the
separate duplicate-cleanup sweep must use **identical** logic:
`userId` (string-compared) + `normalizeServerUrl(serverUrl)` + `database`.

```dart
// storeAccount() — upsert key
final normalizedUrl = normalizeServerUrl(session.serverUrl);
final existingIndex = _storedAccounts.indexWhere(
  (account) =>
      account['userId']?.toString() == accountData['userId'] &&
      normalizeServerUrl(account['serverUrl']?.toString() ?? '') == normalizedUrl &&
      account['database'] == accountData['database'],
);
```

```dart
// _cleanupDuplicateAccounts() — sweep key, must match the fields above
final userId = account['userId']?.toString() ?? '';
final serverUrl = normalizeServerUrl(account['serverUrl']?.toString() ?? '');
final database = account['database']?.toString() ?? '';
final key = '${userId}_${serverUrl}_$database';
```

Call `_cleanupDuplicateAccounts()` right after every `storeAccount()`
upsert, not just once at cold start — otherwise a duplicate this call just
created (or exposed) sits there until the next full app restart.

Also make sure `storeAccount()` fetches the account's display
name/photo using an **isolated** `OdooClient(session.serverUrl,
sessionId: session.odooSession)`, never the app's shared/global client —
right after an "Add Account" or "Switch Account" flow the shared client may
already be authenticated as a *different* account, and reading
`session.userId` through it can cache the wrong photo/name into this
record permanently.

### 4. Fix the Switch Accounts list widget

In the widget that renders the list (`switch_account_widget.dart` or
equivalent):

**Remove any pre-filter that excludes by `userId` alone**, before the real
identity check runs:

```dart
// BEFORE (bug): excludes ANY account sharing the current userId, on ANY
// server/database, and often compares String to int so this silently
// never even fires.
final otherAccounts = sessionService.storedAccounts.where((account) {
  final currentSession = sessionService.currentSession;
  if (currentSession == null) return false;
  if (account['userId'] == currentSession.userId) return false; // <-- delete
  return !_isCurrentAccount(account, sessionService);
}).toList();
```

```dart
// AFTER: the one correct identity check is sufficient on its own.
final otherAccounts = sessionService.storedAccounts.where((account) {
  final currentSession = sessionService.currentSession;
  if (currentSession == null) return false;
  return !_isCurrentAccount(account, sessionService);
}).toList();
```

**Normalize both sides of the `serverUrl` comparison** in
`_isCurrentAccount()`:

```dart
bool _isCurrentAccount(Map<String, dynamic> account, SessionService sessionService) {
  final currentSession = sessionService.currentSession;
  if (currentSession == null) return false;

  return account['userId']?.toString() == currentSession.userId.toString() &&
      normalizeServerUrl(account['serverUrl']?.toString() ?? '') ==
          normalizeServerUrl(currentSession.serverUrl) &&
      account['database'] == currentSession.database;
}
```

**Do the same in `_removeAccount()`** (or wherever a row is matched back to
its stored-accounts index for deletion) — match on the full
`userId + serverUrl (normalized) + database` triple, not `userId` alone,
so removing one row can't hit the wrong account when two different
databases happen to share a numeric user id:

```dart
final accountIndex = sessionService.storedAccounts.indexWhere(
  (stored) =>
      stored['userId']?.toString() == account['userId']?.toString() &&
      normalizeServerUrl(stored['serverUrl']?.toString() ?? '') ==
          normalizeServerUrl(account['serverUrl']?.toString() ?? '') &&
      stored['database'] == account['database'],
);
```

### 5. Fix the avatar image list

Still in the switch-account widget's avatar builder:

```dart
// BEFORE (bug): unauthenticated request + cache key defeated by a
// per-build timestamp.
final timestamp = DateTime.now().millisecondsSinceEpoch;
final avatarUrl =
    '$serverUrl/web/image?model=res.users&id=$userId&field=image_128&unique=$timestamp';

return CachedNetworkImage(
  imageUrl: avatarUrl,
  fit: BoxFit.cover,
  ...
);
```

```dart
// AFTER: scoped to this row's own account via its stored session cookie,
// with a stable cache key so two different accounts can never collide on
// the same cached image even if their numeric user ids coincide across
// databases.
final avatarUrl =
    '$serverUrl/web/image?model=res.users&id=$userId&field=image_128';

final sessionId = account?['sessionId'] as String?;
final database = account?['database'] as String?;

return CachedNetworkImage(
  imageUrl: avatarUrl,
  cacheKey: '${serverUrl}_${database}_${userId}_avatar',
  httpHeaders: (sessionId != null && sessionId.isNotEmpty)
      ? {'Cookie': 'session_id=$sessionId'}
      : null,
  fit: BoxFit.cover,
  ...
  errorWidget: (context, url, error) => _buildDefaultAvatar(isCurrent, isDark, account),
);
```

This requires `sessionId` to already be present in the stored account map
(set in `storeAccount()` as `'sessionId': session.sessionId`) — confirm
that field exists before relying on it.

Prefer a base64 `imageBase64` field on the stored account (fetched once at
`storeAccount()` time, see step 3) over the network call entirely when
present — fall back to the network avatar only when it's missing, and fall
back further to an initials/default avatar on any load error.

### 6. Bonus: watch for a copy-paste always-true ternary

While making these edits, also check the 2FA-fallback / re-auth branch of
the account-switch flow for a protocol-detection ternary like this:

```dart
// BUG: both branches are the same, so this always evaluates to https://.
final protocol = baseurl.startsWith("https://") ? "https://" : "https://";
```

It should read:

```dart
final protocol = baseurl.startsWith("https://") ? "https://" : "http://";
```

This isn't part of the URL-normalization root cause above, but it's the
same class of subtle logic bug and was found sitting right next to this
code in one app — worth a quick grep (`startsWith("https://")`) while
you're already in this file.

## Verification Checklist

After applying the above to the target app:

1. `grep -rn "startsWith('http://')" lib/` and confirm every remaining hit
   is unrelated UI validation, not account identity.
2. Confirm every `storeAccount(` call site is reachable from a real login
   success path (normal login, add-account, 2FA/session-restore).
3. Confirm `storeAccount()`'s existing-account check and
   `_cleanupDuplicateAccounts()`'s dedupe key use the exact same fields and
   normalization.
4. Confirm `_isCurrentAccount()` and `_removeAccount()` (or equivalents)
   normalize `serverUrl` on both sides of the comparison.
5. Confirm the avatar image request sends a `Cookie: session_id=...` header
   scoped to that row's own account, and uses a stable
   `server_database_userId` cache key (not a timestamp).
6. Run `flutter analyze lib` (project-wide) and confirm no new errors
   (pre-existing lint-level infos/warnings are fine).
7. Manually test on a real server with at least two accounts on two
   different databases (or two different servers) that happen to share a
   numeric user id if possible: confirm the current account never appears
   as "switchable", confirm both accounts consistently appear/disappear
   correctly across app restarts, and confirm each account's avatar in the
   list matches that account, not whichever was logged in most recently.
