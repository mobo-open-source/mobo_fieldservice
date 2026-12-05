/// The server answered a JSON-RPC call with a web page instead of JSON.
///
/// `odoo_rpc` runs `json.decode(response.body)` on every reply without
/// looking at the status code or content type, so any HTML body -- a proxy's
/// "502 Bad Gateway", Odoo's own "500 Internal Server Error" page, a login
/// redirect for a dead session, a tunnel's interstitial -- surfaces as the
/// unhelpful `FormatException: Unexpected character (at character 1)
/// <!DOCTYPE html>`. This type names what actually happened, and its
/// [toString] is already a sentence a user can read, so providers that show
/// `error.toString()` need no special-casing.
class NonJsonResponseException implements Exception {
  /// The page's `<title>` (e.g. "502 Bad Gateway"), when it has one.
  final String? pageTitle;

  /// The first part of the body, kept for debug logs only.
  final String snippet;

  const NonJsonResponseException({this.pageTitle, this.snippet = ''});

  /// True when [e] is the decode failure `odoo_rpc` throws for an HTML body.
  static bool isHtmlDecodeError(Object e) {
    if (e is! FormatException) return false;
    final source = e.source;
    final text = (source is String && source.isNotEmpty)
        ? source
        : e.toString();
    final head = text.trimLeft();
    final lower = head.length > 512
        ? head.substring(0, 512).toLowerCase()
        : head.toLowerCase();
    return lower.startsWith('<') ||
        lower.contains('<!doctype') ||
        lower.contains('<html');
  }

  /// Wraps [e] when it is an HTML decode failure, otherwise returns null.
  static NonJsonResponseException? tryFrom(Object e) {
    if (!isHtmlDecodeError(e)) return null;
    final source = (e as FormatException).source;
    final body = source is String ? source : e.toString();
    final title = RegExp(
      r'<title[^>]*>(.*?)</title>',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(body)?.group(1);
    final cleanTitle = title?.replaceAll(RegExp(r'\s+'), ' ').trim();
    return NonJsonResponseException(
      pageTitle: (cleanTitle == null || cleanTitle.isEmpty)
          ? null
          : (cleanTitle.length > 80
                ? '${cleanTitle.substring(0, 80)}…'
                : cleanTitle),
      snippet: body.length > 300 ? body.substring(0, 300) : body,
    );
  }

  /// User-readable sentence explaining that a web page came back instead of data.
  String get message {
    final named = pageTitle == null ? '' : ' ("$pageTitle")';
    return 'The server returned a web page instead of data$named. It may be '
        'restarting or busy, or your session may have expired. Please try '
        'again.';
  }

  @override
  String toString() => message;
}
