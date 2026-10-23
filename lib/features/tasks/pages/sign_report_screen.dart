import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

class SignReport extends StatefulWidget {
  final String url;
  final String sessionId;
  final String taskName;

  const SignReport({
    super.key,
    required this.url,
    required this.sessionId,
    required this.taskName,
  });

  @override
  State<SignReport> createState() => _SignReportState();
}

class _SignReportState extends State<SignReport> {
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _injectSessionCookie();
  }

  Future<void> _injectSessionCookie() async {
    final uri = Uri.parse(widget.url);
    await CookieManager.instance().setCookie(
      url: WebUri('${uri.scheme}://${uri.host}'),
      name: 'session_id',
      value: widget.sessionId,
      path: '/',
      isHttpOnly: true,
      isSecure: uri.scheme == 'https',
    );
  }

  /// Only the customer-facing report/signature page belongs in this screen.
  /// Odoo's own backend (the app grid, `/odoo/...`, `/web...`) must never
  /// appear: the internal user's session is valid there, so a "back to edit
  /// mode" link or the post-signature redirect would otherwise land on the
  /// full Odoo UI inside the app.
  bool _isBackend(Uri uri) {
    final path = uri.path;
    return path == '/odoo' ||
        path.startsWith('/odoo/') ||
        path == '/web' ||
        path == '/web/' ||
        path.startsWith('/web/login') ||
        path.startsWith('/web/session') ||
        path.startsWith('/web/webclient');
  }

  bool _isAllowed(Uri target) {
    final base = Uri.parse(widget.url);
    final sameHost = target.host == base.host && target.port == base.port;
    if (!sameHost) return false;
    return !_isBackend(target);
  }

  bool _closing = false;
  bool _signed = false;

  /// Leaves the screen once signing is over (or the page tried to go to the
  /// Odoo backend), instead of showing that backend.
  void _finish() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.pop(context, _signed);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        title: Text(
          'Sign Report',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
      body: SafeArea(top: false, child: Stack(
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(widget.url)),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              useShouldOverrideUrlLoading: true,
              mediaPlaybackRequiresUserGesture: false,
              clearCache: false,
              useOnLoadResource: true,
              mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
            ),
            shouldOverrideUrlLoading: (controller, action) async {
              final target = action.request.url;
              if (target == null) return NavigationActionPolicy.ALLOW;
              final uri = Uri.tryParse(target.toString());
              if (uri == null) return NavigationActionPolicy.CANCEL;
              // Sub-resources are not navigations, so this only sees pages.
              if (_isAllowed(uri)) return NavigationActionPolicy.ALLOW;
              if (uri.host == Uri.parse(widget.url).host && _isBackend(uri)) {
                _finish();
              }
              return NavigationActionPolicy.CANCEL;
            },
            // The signature is submitted with a JSON call to
            // `/my/tasks/<id>/worksheet/sign/<source>`; once that request has
            // finished the report is signed, so go back to the app instead
            // of leaving the customer on Odoo's web page.
            onLoadResource: (controller, resource) {
              final url = resource.url?.toString() ?? '';
              if (!_signed && url.contains('/worksheet/sign/')) {
                _signed = true;
                Future.delayed(const Duration(milliseconds: 900), _finish);
              }
            },
            // Browser-history back / forward never reach
            // shouldOverrideUrlLoading, so watch the URL itself: reaching
            // Odoo's home or backend means leave, not show it.
            onUpdateVisitedHistory: (controller, url, isReload) {
              final uri = url == null ? null : Uri.tryParse(url.toString());
              if (uri != null && _isBackend(uri)) _finish();
            },
            onLoadStart: (c, u) => setState(() => _isLoading = true),
            onLoadStop: (c, u) {
              setState(() => _isLoading = false);
              // Fallback for a redirect that slipped past the check above.
              final uri = u == null ? null : Uri.tryParse(u.toString());
              if (uri != null && _isBackend(uri)) _finish();
            },
            onReceivedError: (c, r, e) => setState(() => _isLoading = false),
          ),
          if (_isLoading)
            Center(child: CircularProgressIndicator(color: primaryColor)),
        ],
      )),
    );
  }
}
