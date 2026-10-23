/// Canonicalizes a user-typed or persisted Odoo server URL so every code
/// path that produces or compares one (login, "Add Account", account
/// switching, session restore, and the stored-accounts identity checks)
/// agrees on the exact same string for what is semantically the same
/// server.
///
/// Before this existed, each of those places normalized independently and
/// inconsistently -- some trimmed whitespace, some added a missing scheme,
/// only one stripped a trailing slash, and none lowercased the host. Two
/// requests for the literal same server (e.g. `https://srv.example.com/`
/// typed via "Add Account" vs `https://srv.example.com` typed via the
/// normal login screen) produced two DIFFERENT strings, which is what let
/// the same account be stored as two separate rows -- and, depending on
/// which row a later exact-string match happened to land on, made the
/// Switch Accounts list either show the current account as an "other"
/// account, or silently drop a genuinely different one.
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
    /// Malformed enough that `Uri.parse` can't make sense of it -- fall
    /// back to a plain trailing-slash strip rather than throwing, so a
    /// weird-but-still-usable URL doesn't crash whatever called this.
    var result = trimmed;
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }
}
