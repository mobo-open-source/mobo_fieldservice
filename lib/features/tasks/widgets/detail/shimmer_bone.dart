import 'package:flutter/material.dart';

/// A solid rounded rectangle used as a placeholder block in shimmer skeletons.
class ShimmerBone extends StatelessWidget {
  /// Width of the placeholder block.
  final double width;
  /// Height of the placeholder block.
  final double height;
  /// Fill colour of the block (the shimmer effect is applied by an ancestor).
  final Color base;
  /// Corner radius of the block.
  final double radius;

  const ShimmerBone({
    super.key,
    required this.width,
    required this.height,
    required this.base,
    this.radius = 6,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: base,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}
