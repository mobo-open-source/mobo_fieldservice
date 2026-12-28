import 'dart:io';

import 'package:carousel_slider/carousel_slider.dart';
import 'package:dots_indicator/dots_indicator.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/const/app_colors.dart';
import 'server_setup_screen.dart';

/// One onboarding slide. [image] is an asset path; leave it null until the
/// artwork is ready and the slide shows the app logo on Mobo instead.
class _Slide {
  final String? image;
  final String title;
  final String description;

  const _Slide({this.image, required this.title, required this.description});
}

/// First-launch onboarding, same as mobo_CRM's Get Started screen: full-
/// screen slides that auto-advance every 4 seconds under a dark gradient,
/// the current slide's title and description, a Get Started button and the
/// page dots. Get Started marks onboarding as seen and opens Server Setup.
///
/// Shown by [AppEntry] only while nobody is logged in and this has never
/// been completed (`hasSeenGetStarted`).
class GetStartedScreen extends StatefulWidget {
  const GetStartedScreen({super.key});

  /// SharedPreferences key, shared with [AppEntry].
  static const seenKey = 'hasSeenGetStarted';

  @override
  State<GetStartedScreen> createState() => _GetStartedScreenState();
}

/// State for [GetStartedScreen]; tracks the visible slide and guards against double navigation.
class _GetStartedScreenState extends State<GetStartedScreen> {
  // The artwork is 1560x3376 on the Mobo red (#C03355) with the phones in
  // the upper part, leaving the bottom clear for the text and button.
  /// Path of a slide's picture: `<name>_ios.jpg` shows iPhones, `<name>.jpg`
  /// Android phones.
  static String _platformImage(String name) =>
      Platform.isIOS ? 'assets/${name}_ios.jpg' : 'assets/$name.jpg';

  /// Onboarding slides shown in the carousel.
  static final _slides = [
    _Slide(
      image: _platformImage('01'),
      title: 'Your Field Jobs,\nAll in One Place',
      description:
          "See today's tasks, customers and directions in one place - "
          'everything you need before you head out.',
    ),
    _Slide(
      image: _platformImage('02'),
      title: 'Track Time\non the Go',
      description:
          'Start a timer on any job, pause when you need to, and log your '
          'hours straight to timesheets.',
    ),
    _Slide(
      image: _platformImage('03'),
      title: 'Finish the Job\nRight on Site',
      description:
          'Check in, fill worksheets, add photos and signatures, and close '
          'visits without going back to the office.',
    ),
  ];

  /// Width the slides are decoded at.
  static const _imageWidth = 1080;

  /// Index of the slide currently displayed.
  int _current = 0;
  /// Set once Get Started was tapped so the screen is left only once.
  bool _leaving = false;

  /// Decodes the slides up front so autoplay never shows a blank page.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final slide in _slides) {
      if (slide.image == null) continue;
      precacheImage(
        ResizeImage.resizeIfNeeded(_imageWidth, null, AssetImage(slide.image!)),
        context,
        onError: (_, _) {},
      );
    }
  }

  /// Marks onboarding as seen and replaces this screen with the server setup screen.
  ///
  /// A failure to persist the flag is ignored; onboarding then simply shows again
  /// on the next launch.
  Future<void> _getStarted() async {
    if (_leaving) return;
    _leaving = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(GetStartedScreen.seenKey, true);
    } catch (_) {
      // Not remembered: onboarding shows once more next launch. Harmless.
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, _, _) => const ServerSetupScreen(),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// Builds the responsive layout: stacked over the slides on phones, split carousel and text on tablets.
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 600;

          // Tablets: slides on top, text and button on black below (as the
          // CRM does); phones: everything over the full-screen slides.
          if (wide) {
            return Column(
              children: [
                Expanded(
                  flex: 55,
                  child: _carousel(c.maxHeight * 0.55, c.maxWidth),
                ),
                Expanded(
                  flex: 45,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 48,
                        vertical: 32,
                      ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 560),
                        child: _content(),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          final small = c.maxWidth < 400;
          return Stack(
            children: [
              _carousel(c.maxHeight, c.maxWidth),
              SafeArea(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: small ? 24 : 40,
                    vertical: small ? 20 : 40,
                  ),
                  child: Column(children: [const Spacer(), _content()]),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Builds the auto-playing slide carousel with a darkening gradient over each slide.
  Widget _carousel(double height, double width) {
    return SizedBox(
      height: height,
      width: width,
      child: CarouselSlider(
        options: CarouselOptions(
          height: height,
          autoPlay: true,
          autoPlayInterval: const Duration(seconds: 4),
          viewportFraction: 1,
          onPageChanged: (i, _) => setState(() => _current = i),
        ),
        items: [
          for (final s in _slides)
            Container(
              width: width,
              height: height,
              color: AppColors.primary,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (s.image != null)
                    Align(
                      alignment: Alignment.topCenter,
                      child: Image.asset(
                        s.image!,
                        width: width,
                        cacheWidth: _imageWidth,
                        fit: BoxFit.fitWidth,
                        alignment: Alignment.topCenter,
                      ),
                    )
                  else
                    // Placeholder until the slide's artwork is added: the
                    // white logo in the upper part, clear of the text below.
                    Align(
                      alignment: const Alignment(0, -0.45),
                      child: Image.asset(
                        'assets/logo_white_transparent.png',
                        width: width * 0.42,
                        fit: BoxFit.contain,
                      ),
                    ),
                  // Same darkening as the CRM: it lets the white text and
                  // the Mobo Get Started button stand out on every slide.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black.withValues(alpha: 0.3),
                          Colors.black.withValues(alpha: 0.6),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// Builds the title and description (cross-faded per slide), the Get Started button and the page dots.
  Widget _content() {
    final slide = _slides[_current];
    const textShadow = [
      Shadow(offset: Offset(0, 2), blurRadius: 4, color: Colors.black54),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Title and description cross-fade as the slides change.
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: Column(
            key: ValueKey(_current),
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                slide.title,
                textAlign: TextAlign.center,
                style: GoogleFonts.dmSans(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  height: 1.3,
                  letterSpacing: -0.5,
                  shadows: textShadow,
                ),
              ),
              const SizedBox(height: 15),
              Text(
                slide.description,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 16,
                  color: Colors.white.withValues(alpha: 0.8),
                  height: 1.6,
                  letterSpacing: 0.1,
                  shadows: const [
                    Shadow(
                      offset: Offset(0, 1),
                      blurRadius: 2,
                      color: Colors.black54,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 40),
        SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton(
            onPressed: _getStarted,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              shadowColor: AppColors.primary.withValues(alpha: 0.3),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            child: Text(
              'Get Started',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        DotsIndicator(
          dotsCount: _slides.length,
          position: _current,
          decorator: DotsDecorator(
            activeColor: Colors.white,
            color: Colors.white.withValues(alpha: 0.4),
            size: const Size.square(8),
            activeSize: const Size(16, 8),
            activeShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
            ),
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}
