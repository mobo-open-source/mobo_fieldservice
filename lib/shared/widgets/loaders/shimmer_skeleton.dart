import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Looping highlight sweep applied over [child] (typically placeholder boxes),
/// using the app's shimmer colours for the current theme.
///
/// This is the app's own implementation, separate from the `shimmer` package
/// used by `ListShimmer`.
class Shimmer extends StatefulWidget {
  final Widget child;
  final Duration duration;
  const Shimmer({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 1200),
  });

  @override
  State<Shimmer> createState() => _ShimmerState();
}

/// State for [Shimmer]; runs a repeating controller that drives the sweep.
class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Masks the child with a base-highlight-base gradient that slides across it
  /// as the controller advances.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base      = isDark ? AppColors.shimmerBaseDark  : AppColors.shimmerBaseLight;
    final highlight = isDark ? AppColors.shimmerHighDark  : AppColors.shimmerHighLight;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return ShaderMask(
          shaderCallback: (rect) {
            return LinearGradient(
              colors: [base, highlight, base],
              stops: const [0.3, 0.5, 0.7],
              begin: const Alignment(-3, 0),
              end: const Alignment(3, 0),
              transform: _SlidingGradientTransform(slidePercent: _controller.value),
            ).createShader(rect);
          },
          blendMode: BlendMode.srcATop,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Gradient transform that translates the gradient horizontally by
/// [slidePercent] (0 to 1) of the bounds width, from one side to the other.
class _SlidingGradientTransform extends GradientTransform {
  final double slidePercent;
  const _SlidingGradientTransform({required this.slidePercent});

  /// Shifts the gradient from fully left (0) to fully right (1) of [bounds].
  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(bounds.width * (slidePercent * 2 - 1), 0.0, 0.0);
  }
}

/// Rounded placeholder rectangle with a shimmer, used to build loading
/// skeletons.
class SkeletonBox extends StatelessWidget {
  final double height;
  final double width;
  final BorderRadiusGeometry borderRadius;

  const SkeletonBox({
    super.key,
    required this.height,
    required this.width,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = isDark ? AppColors.shimmerBaseDark : AppColors.shimmerBaseLight;
    return ClipRRect(
      borderRadius: borderRadius,
      child: Shimmer(
        child: Container(height: height, width: width, color: color),
      ),
    );
  }
}

/// Placeholder for a line of text: a [SkeletonBox] with small rounded corners
/// that is full width by default.
class SkeletonLine extends StatelessWidget {
  final double width;
  final double height;
  const SkeletonLine({super.key, this.width = double.infinity, this.height = 14});

  @override
  Widget build(BuildContext context) {
    return SkeletonBox(
      height: height,
      width: width,
      borderRadius: BorderRadius.circular(6),
    );
  }
}
