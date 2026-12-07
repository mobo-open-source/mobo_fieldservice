import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';

/// What the app does with a link from Settings (Documentation, Support,
/// website, social pages, e-mail).
class AppLinks {
  const AppLinks._();

  /// A web address (opened in a browser, or inside the app).
  static bool isWeb(Uri uri) => uri.scheme == 'http' || uri.scheme == 'https';

  /// What to tell the user when nothing on the device can open [uri].
  static String failureMessage(Uri uri) {
    switch (uri.scheme) {
      case 'mailto':
        return 'No email app found on this device.';
      case 'tel':
        return 'No phone app found on this device.';
    }
    return 'No app available to open this link.';
  }
}

/// A web page shown inside the app: Documentation, Support, Help Center, or
/// any web link the device has no browser for.
///
/// Web links used to open in the system's in-app browser tab, which needs a
/// browser that supports it: on an emulator, or a device without one, the
/// request failed at once and the user got "No app available to open this
/// link". This page is the app's own web view, so it opens everywhere.
class InAppWebPage extends StatefulWidget {
  /// Address of the page to load.
  final String url;
  /// Text shown in the app bar.
  final String title;

  const InAppWebPage({super.key, required this.url, this.title = 'Web Page'});

  @override
  State<InAppWebPage> createState() => _InAppWebPageState();
}

/// State for [InAppWebPage]; tracks loading, failure and back-navigation state
/// of the embedded web view.
class _InAppWebPageState extends State<InAppWebPage> {
  /// Controller of the embedded web view, available after it is created.
  InAppWebViewController? _controller;
  /// Whether a page load is in progress (drives the loader overlay).
  bool _isLoading = true;
  /// Whether the web view has earlier history, so system back steps through
  /// the site's pages before leaving this screen.
  bool _canGoBack = false;

  /// Set when the page itself (not an image or script on it) failed to load.
  bool _failed = false;

  /// Clears the error state and reloads the original URL.
  void _retry() {
    setState(() {
      _failed = false;
      _isLoading = true;
    });
    _controller?.loadUrl(urlRequest: URLRequest(url: WebUri(widget.url)));
  }

  /// Refreshes [_canGoBack] from the web view's history, rebuilding only when it
  /// changed.
  Future<void> _syncBack() async {
    final can = await _controller?.canGoBack() ?? false;
    if (mounted && can != _canGoBack) setState(() => _canGoBack = can);
  }

  /// Builds the app bar and web view with a loading overlay and a network error
  /// view.
  ///
  /// Back navigation is intercepted to go back inside the web view first. Links
  /// with non-web schemes (`mailto:`, `tel:`, store intents) are handed to the
  /// system instead of being loaded in the view.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = Theme.of(context).scaffoldBackgroundColor;

    return PopScope(
      // Back goes to the previous page of the site first, then leaves.
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _controller?.goBack();
        await _syncBack();
      },
      child: Scaffold(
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
          child: Stack(
            children: [
              InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(widget.url)),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  useShouldOverrideUrlLoading: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                ),
                onWebViewCreated: (c) => _controller = c,
                // Pages open here only over HTTPS. A plain-HTTP page, a
                // `data:`/`blob:` page (a common way to fake a page) or a
                // link to another app (mailto:, tel:, a store intent) is
                // handed to the system instead. Frames inside a page are
                // left alone.
                shouldOverrideUrlLoading: (c, action) async {
                  final uri = action.request.url;
                  if (uri == null || !action.isForMainFrame) {
                    return NavigationActionPolicy.ALLOW;
                  }
                  final scheme = uri.scheme;
                  if (scheme == 'https' || scheme == 'about') {
                    return NavigationActionPolicy.ALLOW;
                  }
                  if (scheme == 'data' || scheme == 'blob') {
                    return NavigationActionPolicy.CANCEL;
                  }
                  try {
                    await launchUrl(
                      Uri.parse(uri.toString()),
                      mode: LaunchMode.externalApplication,
                    );
                  } catch (_) {}
                  return NavigationActionPolicy.CANCEL;
                },
                onLoadStart: (c, u) {
                  if (mounted) {
                    setState(() {
                      _isLoading = true;
                      _failed = false;
                    });
                  }
                },
                onLoadStop: (c, u) {
                  if (mounted) setState(() => _isLoading = false);
                  _syncBack();
                },
                onUpdateVisitedHistory: (c, u, r) => _syncBack(),
                onReceivedError: (c, request, error) {
                  if ((request.isForMainFrame ?? true) && mounted) {
                    setState(() {
                      _failed = true;
                      _isLoading = false;
                    });
                  }
                },
              ),
              if (_isLoading && !_failed)
                const Center(
                  child: MoboLoader(color: primaryColor),
                ),
              if (_failed)
                Positioned.fill(
                  child: ColoredBox(
                    color: bg,
                    child: CommonErrorWidget.networkError(
                      customMessage:
                          'The page could not be loaded. Check your internet '
                          'connection and try again.',
                      onRetry: _retry,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
