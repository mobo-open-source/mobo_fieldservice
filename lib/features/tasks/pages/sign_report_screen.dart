import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';

/// Full-screen web view of the customer-facing "sign report" page of a task.
///
/// The Odoo session cookie is injected so the page opens without a login,
/// navigation is restricted to that page (never the Odoo backend), and the
/// screen pops with `true` once the signature has been submitted.
class SignReport extends StatefulWidget {
  /// Absolute URL of the report / signature page.
  final String url;
  /// Odoo `session_id` cookie value used to authenticate the web view.
  final String sessionId;
  /// Name of the task being signed.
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

/// State for [SignReport]: tracks loading, signing and closing.
class _SignReportState extends State<SignReport> {
  /// Whether the web view is currently loading a page (shows the loader).
  bool _isLoading = true;
  /// True once the session cookie is set; the web view is only built then,
  /// so its first request already carries the cookie.
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    OdooSessionManager.openWebViews.add(_keepSession);
    _injectSessionCookie();
  }

  @override
  void dispose() {
    OdooSessionManager.openWebViews.remove(_keepSession);
    unawaited(_keepSession());
    super.dispose();
  }

  /// Keeps the app on the id Odoo may have given this page's session.
  Future<void> _keepSession() =>
      OdooSessionManager.adoptWebViewSession(widget.url, widget.sessionId);

  /// Stores the session cookie for the server so the web view is already
  /// logged in when it loads [SignReport.url], then lets the web view be
  /// built. A failure still opens the page (Odoo then asks to sign in).
  Future<void> _injectSessionCookie() async {
    try {
      final uri = Uri.parse(widget.url);
      await CookieManager.instance().setCookie(
        url: WebUri('${uri.scheme}://${uri.authority}'),
        name: 'session_id',
        value: widget.sessionId,
        path: '/',
        isHttpOnly: true,
        isSecure: uri.scheme == 'https',
      );
    } catch (_) {}
    if (mounted) setState(() => _ready = true);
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

  /// Whether the web view may navigate to [target]: same host and port as
  /// [SignReport.url] and not an Odoo backend page.
  bool _isAllowed(Uri target) {
    final base = Uri.parse(widget.url);
    final sameHost = target.host == base.host && target.port == base.port;
    if (!sameHost) return false;
    return !_isBackend(target);
  }

  /// Set once [_finish] has popped the screen, to avoid popping twice.
  bool _closing = false;
  /// Set once the signature request has been seen; returned to the caller on pop.
  bool _signed = false;

  /// Leaves the screen once signing is over (or the page tried to go to the
  /// Odoo backend), instead of showing that backend.
  void _finish() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.pop(context, _signed);
  }

  /// Builds the app bar and the web view, with a loader overlay while a page
  /// loads. The web view blocks navigation to disallowed pages and leaves the
  /// screen when the signature is submitted or the backend is reached.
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
      body: SafeArea(top: false, child: !_ready
          ? Center(child: MoboLoader(color: primaryColor))
          : Stack(
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(
              url: WebUri(widget.url),
              headers: OdooSessionManager.skipSessionRotationHeader,
            ),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              useShouldOverrideUrlLoading: true,
              mediaPlaybackRequiresUserGesture: false,
              clearCache: false,
              useOnLoadResource: true,
              // The page carries the user's session: never let an HTTPS
              // page pull in plain-HTTP scripts or frames.
              mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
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
              unawaited(_keepSession());
              // Fallback for a redirect that slipped past the check above.
              final uri = u == null ? null : Uri.tryParse(u.toString());
              if (uri != null && _isBackend(uri)) _finish();
            },
            onReceivedError: (c, r, e) => setState(() => _isLoading = false),
          ),
          if (_isLoading)
            Center(child: MoboLoader(color: primaryColor)),
        ],
      )),
    );
  }
}
