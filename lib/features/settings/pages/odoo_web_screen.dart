import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/core/services/odoo_session_manager.dart';

/// Where a record lives in Odoo's web client, per server version.
///
/// Odoo 17 and older address a record with a hash (`/web#model=..&id=..`);
/// Odoo 18+ moved to path URLs (`/odoo/<model>/<id>`). Opening the generic
/// "Companies" action instead (`#action=base.action_res_company_form`) lands
/// on the LIST of companies, not on the company the user asked for.
class OdooWebLinks {
  OdooWebLinks._();

  /// Extracts the leading integer of an Odoo [version] string (for example
  /// `18.0` gives 18); returns 0 when missing or unparsable.
  static int _major(String? version) {
    final m = RegExp(r'\d+').firstMatch(version ?? '');
    return m == null ? 0 : int.tryParse(m.group(0)!) ?? 0;
  }

  /// Returns [serverUrl] trimmed and without trailing slashes.
  static String _base(String serverUrl) =>
      serverUrl.trim().replaceFirst(RegExp(r'/+$'), '');

  /// Form view of one record.
  static String record(
    String serverUrl,
    String? version, {
    required String model,
    required int id,
  }) {
    final base = _base(serverUrl);
    return _major(version) >= 18
        ? '$base/odoo/$model/$id'
        : '$base/web#model=$model&id=$id&view_type=form';
  }

  /// The signed-in user's own Odoo account (their user record).
  static String myAccount(
    String serverUrl,
    String? version, {
    required int userId,
  }) => record(serverUrl, version, model: 'res.users', id: userId);

  /// The company the app is currently working in.
  static String company(
    String serverUrl,
    String? version, {
    required int companyId,
  }) => record(serverUrl, version, model: 'res.company', id: companyId);
}

/// Shows a page of the user's own Odoo inside the app, already signed in
/// (the app's session cookie is handed to the web view) and working in the
/// company that is active in the app (`cids` cookie, which Odoo's web client
/// reads to pick the company).
class OdooWebScreen extends StatefulWidget {
  /// Full Odoo web client URL to open.
  final String url;
  /// Text shown in the app bar.
  final String title;
  /// Odoo `session_id` value injected as a cookie so the web view is signed in.
  final String sessionId;
  /// Company to select in the web client through the `cids` cookie; no cookie is
  /// set when null.
  final int? companyId;

  const OdooWebScreen({
    super.key,
    required this.url,
    required this.title,
    required this.sessionId,
    this.companyId,
  });

  @override
  State<OdooWebScreen> createState() => _OdooWebScreenState();
}

/// State for [OdooWebScreen]; installs the cookies before the web view loads.
class _OdooWebScreenState extends State<OdooWebScreen> {
  /// True once the session cookies have been set and the web view may be built.
  bool _ready = false;
  /// Whether a page load is in progress (drives the loader overlay).
  bool _isLoading = true;

  /// The Odoo server's origin (`scheme://host:port`). The signed-in web view
  /// only navigates within it; see [_keepOnServer].
  late final Uri _serverOrigin = () {
    final uri = Uri.parse(widget.url);
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.port);
  }();

  /// Keeps the signed-in web view on the Odoo server.
  ///
  /// The page carries the user's session, so following a link to another
  /// site inside it would show that site in a screen the user trusts as
  /// their Odoo. Page navigations to any other origin -- and links such as
  /// `tel:` or `mailto:` -- are handed to the system instead. Frames inside
  /// an Odoo page and in-page schemes (`about:`, `data:`, `blob:`,
  /// `javascript:`) are left alone.
  Future<NavigationActionPolicy> _keepOnServer(
    InAppWebViewController controller,
    NavigationAction action,
  ) async {
    final target = action.request.url;
    if (target == null || !action.isForMainFrame) {
      return NavigationActionPolicy.ALLOW;
    }
    const inPage = {'about', 'data', 'blob', 'javascript'};
    if (inPage.contains(target.scheme)) return NavigationActionPolicy.ALLOW;

    final sameServer = target.scheme == _serverOrigin.scheme &&
        target.host == _serverOrigin.host &&
        target.port == _serverOrigin.port;
    if (sameServer) return NavigationActionPolicy.ALLOW;

    try {
      await launchUrl(Uri.parse(target.toString()),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      // Nothing can open it: the navigation is still blocked.
    }
    return NavigationActionPolicy.CANCEL;
  }

  @override
  void initState() {
    super.initState();
    OdooSessionManager.openWebViews.add(_keepSession);
    _prepare();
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

  /// Writes the `session_id` (and, if known, `cids`) cookies for the server's
  /// origin, then marks the screen ready.
  ///
  /// Failures are ignored: the page still opens and Odoo simply asks the user to
  /// sign in.
  Future<void> _prepare() async {
    try {
      final uri = Uri.parse(widget.url);
      final origin = WebUri('${uri.scheme}://${uri.authority}');
      final cookies = CookieManager.instance();
      await cookies.setCookie(
        url: origin,
        name: 'session_id',
        value: widget.sessionId,
        path: '/',
        isHttpOnly: true,
        isSecure: uri.scheme == 'https',
      );
      if (widget.companyId != null) {
        await cookies.setCookie(
          url: origin,
          name: 'cids',
          value: '${widget.companyId}',
          path: '/',
          isSecure: uri.scheme == 'https',
        );
      }
    } catch (_) {
      // The page still opens; Odoo just asks to sign in.
    }
    if (mounted) setState(() => _ready = true);
  }

  /// Builds the app bar and the web view, showing a loader until cookies are set
  /// and while pages load.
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
          widget.title,
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: !_ready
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
                      mediaPlaybackRequiresUserGesture: false,
                      // Signed-in page: no plain-HTTP content inside HTTPS.
                      mixedContentMode:
                          MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                      useShouldOverrideUrlLoading: true,
                    ),
                    shouldOverrideUrlLoading: _keepOnServer,
                    onLoadStart: (c, u) => setState(() => _isLoading = true),
                    onLoadStop: (c, u) {
                      setState(() => _isLoading = false);
                      unawaited(_keepSession());
                    },
                    onReceivedError: (c, r, e) =>
                        setState(() => _isLoading = false),
                  ),
                  if (_isLoading)
                    Center(
                      child: MoboLoader(color: primaryColor),
                    ),
                ],
              ),
      ),
    );
  }
}
