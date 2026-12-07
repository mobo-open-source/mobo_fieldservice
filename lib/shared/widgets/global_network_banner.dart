import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/services/connectivity_service.dart';

/// Animated full-width banner that appears at the top of the main shell.
///
/// - Goes offline → slides down an orange bar with "No internet connection".
/// - Comes back online → bar turns green with "Back online", then slides up
///   after 3 seconds.
///
/// The widget has zero height when fully online so it never takes up space.
class GlobalNetworkBanner extends StatefulWidget {
  const GlobalNetworkBanner({super.key});

  @override
  State<GlobalNetworkBanner> createState() => _GlobalNetworkBannerState();
}

/// State of [GlobalNetworkBanner]: tracks connectivity and shows or hides
/// the offline banner.
class _GlobalNetworkBannerState extends State<GlobalNetworkBanner> {
  bool _isOnline = true;
  bool _showBackOnline = false;
  Timer? _hideTimer;
  StreamSubscription<bool>? _sub;

  /// Probes connectivity once for the initial state, then subscribes to
  /// connectivity changes; a transition back online shows the green banner for
  /// three seconds.
  @override
  void initState() {
    super.initState();
    // Seed from a quick async probe so the banner reflects reality on first build.
    ConnectivityService.instance.hasInternetAccess().then((v) {
      if (mounted && _isOnline != v) setState(() => _isOnline = v);
    });

    _sub = ConnectivityService.instance.onInternetChanged.listen((isOnline) {
      if (!mounted) return;
      setState(() {
        if (isOnline && !_isOnline) {
          // Transitioned offline → online: show green banner for 3 s.
          _showBackOnline = true;
          _hideTimer?.cancel();
          _hideTimer = Timer(const Duration(seconds: 3), () {
            if (mounted) setState(() => _showBackOnline = false);
          });
        } else if (!isOnline) {
          // Went offline: cancel any pending "back online" hide timer.
          _hideTimer?.cancel();
          _showBackOnline = false;
        }
        _isOnline = isOnline;
      });
    });
  }

  /// Cancels the connectivity subscription and the pending hide timer.
  @override
  void dispose() {
    _sub?.cancel();
    _hideTimer?.cancel();
    super.dispose();
  }

  /// Builds the banner, animating its height between 0 and 32 depending on
  /// whether it is offline or briefly showing "Back online".
  @override
  Widget build(BuildContext context) {
    final bool showOffline = !_isOnline;
    final bool visible = showOffline || _showBackOnline;

    final Color bannerColor = showOffline
        ? const Color(0xFFE65100) // deep orange for offline
        : const Color(0xFF2E7D32); // dark green for back online

    final String label = showOffline
        ? 'No internet connection'
        : 'Back online — seamless experience restored';

    final IconData icon = showOffline ? Icons.wifi_off_rounded : Icons.wifi_rounded;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
      height: visible ? 32 : 0,
      color: bannerColor,
      child: visible
          ? SafeArea(
              bottom: false,
              top: false,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Colors.white, size: 14),
                  const SizedBox(width: 8),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
            )
          : null,
    );
  }
}
