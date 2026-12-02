import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../app/app_entry.dart';

/// Full-screen splash that plays the Field Service intro video on launch,
/// then hands over to [AppEntry] (which decides between Get Started, Server
/// Setup, the app lock and the home screen). Same behaviour as mobo_CRM's
/// splash:
///
/// - the video fills the screen (cover) over a Mobo background, with the
///   status / navigation bars hidden while it plays;
/// - it moves on when the video ends, with a timer as a backstop in case the
///   end is never reported, or after a moment if the video can't load;
/// - it plays once per app run: coming back to the splash later moves on
///   straight away.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

/// State for [SplashScreen]: owns the video controller, the backstop timer and
/// the one-time navigation to [AppEntry].
class _SplashScreenState extends State<SplashScreen> {
  /// Asset path of the intro video.
  static const _videoAsset = 'assets/splash/field_service.mp4';

  /// Whether the video has already played during this app run.
  static bool _hasPlayedOnce = false;

  /// Controller for the intro video; null until [_initVideo] creates it.
  VideoPlayerController? _controller;
  /// Whether the video has been initialised and can be drawn.
  bool _ready = false;

  /// The end-of-video listener and the backstop timer can both try to move
  /// on; only the first one does.
  bool _navigated = false;
  Timer? _backstop;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

    if (_hasPlayedOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _goNext());
      return;
    }
    _hasPlayedOnce = true;
    _initVideo();
  }

  /// Loads and plays the intro video, then arms a backstop timer of the video
  /// length plus a margin. If loading fails the splash moves on after a second.
  Future<void> _initVideo() async {
    try {
      final controller = VideoPlayerController.asset(_videoAsset);
      _controller = controller;
      await controller.initialize();
      if (!mounted) return;
      setState(() => _ready = true);
      controller.addListener(_onVideoTick);
      await controller.play();
      // Backstop: the video's own length plus a little.
      _backstop = Timer(
        controller.value.duration + const Duration(milliseconds: 600),
        _goNext,
      );
    } catch (_) {
      _backstop = Timer(const Duration(seconds: 1), _goNext);
    }
  }

  /// Controller listener that moves on once playback reaches the end.
  void _onVideoTick() {
    final v = _controller?.value;
    if (v == null || !v.isInitialized) return;
    if (v.duration > Duration.zero && v.position >= v.duration) _goNext();
  }

  /// Restores the system bars and replaces the splash with [AppEntry] using a
  /// fade. Safe to call repeatedly; only the first call has any effect.
  void _goNext() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _backstop?.cancel();
    _restoreSystemBars();
    Navigator.of(context).pushAndRemoveUntil(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) => const AppEntry(),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
      (_) => false,
    );
  }

  /// Brings the status and navigation bars back. Going straight from
  /// immersiveSticky to edgeToEdge keeps them hidden on Android 11+, so every
  /// overlay is shown first.
  static void _restoreSystemBars() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  void dispose() {
    _backstop?.cancel();
    _controller?.removeListener(_onVideoTick);
    _controller?.dispose();
    _restoreSystemBars();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).primaryColor;
    final controller = _controller;

    return Scaffold(
      backgroundColor: primary,
      body: Stack(
        children: [
          Positioned.fill(child: ColoredBox(color: primary)),
          if (_ready && controller != null)
            Positioned.fill(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: controller.value.size.width,
                  height: controller.value.size.height,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
