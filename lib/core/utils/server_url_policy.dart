import 'dart:io';

/// Thrown when the app is asked to talk to a server address that
/// [ServerUrlPolicy] does not allow (plain `http://` to a public host).
class InsecureServerException implements Exception {
  /// User-facing explanation.
  final String message;

  const InsecureServerException([this.message = ServerUrlPolicy.message]);

  @override
  String toString() => message;
}

/// Which Odoo server addresses the app may send a password or session to.
///
/// `https://` is always allowed. Plain `http://` is allowed only for hosts on
/// a private network -- `localhost`, private and link-local IP ranges,
/// `100.64.0.0/10` (carrier-grade NAT, also used by VPNs such as Tailscale),
/// IPv6 unique-local/link-local addresses, single-label host names and the
/// local-only suffixes `.local`, `.lan`, `.home.arpa`, `.internal`,
/// `.localhost`. Anything else over `http://` would send the login and the
/// session cookie across the internet in the clear, so it is refused.
///
/// The platform settings (`usesCleartextTraffic` on Android) can't express
/// "private hosts only", and Dart's own HTTP client doesn't consult them
/// anyway, so this check is what enforces the rule.
class ServerUrlPolicy {
  ServerUrlPolicy._();

  /// Shown when a public `http://` address is refused.
  static const message =
      'This server uses HTTP over the internet, which would send your password '
      'and data unencrypted. Use the https:// address of the server. Plain '
      'HTTP is only allowed for servers on a local network or VPN.';

  /// Host-name suffixes that only resolve on a local network.
  static const _localSuffixes = [
    '.local',
    '.lan',
    '.home.arpa',
    '.internal',
    '.localhost',
  ];

  /// Whether [url] may be used: `https://`, or `http://` to a private host.
  /// A URL without a scheme is treated as `https://` (the app's default).
  static bool isAllowed(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme.isEmpty || scheme == 'https') return true;
    if (scheme != 'http') return false;
    return isPrivateHost(uri.host);
  }

  /// Null when [url] is allowed, else the message to show.
  static String? violation(String url) => isAllowed(url) ? null : message;

  /// Throws [InsecureServerException] when [url] is not allowed.
  static void ensureAllowed(String url) {
    if (!isAllowed(url)) throw const InsecureServerException();
  }

  /// Whether [host] (a name or an IP literal) is on a private network.
  static bool isPrivateHost(String host) {
    var h = host.trim().toLowerCase();
    if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
    if (h.endsWith('.')) h = h.substring(0, h.length - 1);
    if (h.isEmpty) return false;
    if (h == 'localhost') return true;

    final ip = InternetAddress.tryParse(h);
    if (ip != null) return _isPrivateIp(ip);

    if (!h.contains('.')) return true; // single-label name, e.g. "odoo"
    return _localSuffixes.any(h.endsWith);
  }

  /// Whether [ip] is loopback, private, link-local, CGNAT or IPv6 ULA.
  static bool _isPrivateIp(InternetAddress ip) {
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4) {
      return b[0] == 127 || // loopback
          b[0] == 10 || // 10.0.0.0/8
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || // 172.16.0.0/12
          (b[0] == 192 && b[1] == 168) || // 192.168.0.0/16
          (b[0] == 169 && b[1] == 254) || // link-local
          (b[0] == 100 && b[1] >= 64 && b[1] <= 127); // 100.64.0.0/10
    }
    if (ip.isLoopback) return true; // ::1
    // IPv4-mapped (::ffff:a.b.c.d): judge the embedded IPv4 address.
    final mapped = b.sublist(0, 10).every((x) => x == 0) &&
        b[10] == 0xff &&
        b[11] == 0xff;
    if (mapped) {
      return _isPrivateIp(InternetAddress.fromRawAddress(b.sublist(12)));
    }
    return (b[0] & 0xfe) == 0xfc || // fc00::/7 unique local
        (b[0] == 0xfe && (b[1] & 0xc0) == 0x80); // fe80::/10 link-local
  }
}
