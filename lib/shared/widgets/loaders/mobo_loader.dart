import 'package:flutter/material.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';

/// The app's one loading animation: the staggered "sound-wave" bars that also
/// play when entering the main screen. Use it in place of
/// `CircularProgressIndicator` everywhere.
///
/// Sizing: with an explicit [size] it is that big; inside a tight box (a
/// `SizedBox(width: 18, height: 18)`) it fills the box; otherwise it is 40.
class MoboLoader extends StatelessWidget {
  /// Creates a loader; [size] is optional (see the class documentation).
  const MoboLoader({super.key, this.color, this.size});

  /// Defaults to the theme's primary (Mobo) colour.
  final Color? color;
  final double? size;

  /// Builds the loader, using [size] if given, the box size when placed in a
  /// tight box, and 40 otherwise.
  @override
  Widget build(BuildContext context) {
    final resolved = color ?? Theme.of(context).primaryColor;
    if (size != null) {
      return LoadingAnimationWidget.staggeredDotsWave(
          color: resolved, size: size!);
    }
    return LayoutBuilder(
      builder: (context, c) {
        final tight = c.hasTightWidth && c.hasTightHeight;
        final s = tight ? (c.maxWidth < c.maxHeight ? c.maxWidth : c.maxHeight) : 40.0;
        return Center(
          child: LoadingAnimationWidget.staggeredDotsWave(
              color: resolved, size: s),
        );
      },
    );
  }
}

/// A submit button's busy state: the loader then the label, as in
/// "▂▅▃ Saving…". Drop it in as the button's child while a request is in
/// flight.
class ButtonLoading extends StatelessWidget {
  const ButtonLoading({
    super.key,
    this.label = 'Saving...',
    this.color = Colors.white,
    this.fontSize = 15,
    this.loaderSize = 28,
  });

  final String label;
  final Color color;
  final double fontSize;

  /// Smaller in compact (non-48px) buttons so loading doesn't make them grow.
  final double loaderSize;

  /// Builds the animated loader followed by [label].
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        LoadingAnimationWidget.staggeredDotsWave(
          color: color,
          size: loaderSize,
        ),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}
