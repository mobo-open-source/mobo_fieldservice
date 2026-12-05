import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import 'initials_avatar.dart';

/// The user's profile photo, with a shimmer circle wherever the photo isn't
/// ready yet.
///
/// Two moments need it, and both used to show something wrong for a beat:
///  * the profile is still loading ([isLoading]) — the initials of an
///    unknown name ("?") flashed before the real photo arrived;
///  * the photo bytes are there but the image is still decoding — an empty
///    gap, then a pop-in.
/// The shimmer covers both. Once the photo has loaded it fades in; with no
/// photo (or one that can't be decoded) the usual [InitialsAvatar] shows.
///
/// [onColoredSurface] switches the shimmer to translucent white for use on
/// the brand-coloured greeting/header cards, where grey would look dirty.
class ProfileAvatar extends StatelessWidget {
  /// Decoded photo bytes, or null / empty when there is no photo.
  final Uint8List? bytes;
  /// Name used for the initials fallback.
  final String? name;
  /// Diameter of the circular avatar.
  final double diameter;
  /// Whether the profile is still loading; shows only the shimmer.
  final bool isLoading;
  /// Whether to use the translucent-white shimmer for brand-coloured surfaces.
  final bool onColoredSurface;

  const ProfileAvatar({
    super.key,
    required this.bytes,
    required this.name,
    this.diameter = 40,
    this.isLoading = false,
    this.onColoredSurface = false,
  });

  /// Builds the circular shimmer placeholder in colours suited to the theme or
  /// to a coloured surface.
  Widget _shimmer(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = onColoredSurface
        ? Colors.white.withValues(alpha: 0.25)
        : (isDark ? Colors.grey[700]! : Colors.grey[300]!);
    final highlight = onColoredSurface
        ? Colors.white.withValues(alpha: 0.55)
        : (isDark ? Colors.grey[600]! : Colors.grey[100]!);
    return SizedBox(
      width: diameter,
      height: diameter,
      child: Shimmer.fromColors(
        baseColor: base,
        highlightColor: highlight,
        child: const DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }

  /// Builds the shimmer while loading, the initials when there is no usable
  /// photo, or the photo clipped to a circle that fades in once decoded.
  @override
  Widget build(BuildContext context) {
    if (isLoading) return _shimmer(context);

    final data = bytes;
    if (data == null || data.isEmpty) {
      return InitialsAvatar(name: name, diameter: diameter);
    }

    return SizedBox(
      width: diameter,
      height: diameter,
      child: ClipOval(
        child: Image.memory(
          data,
          width: diameter,
          height: diameter,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded) return child;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (frame == null) _shimmer(context),
                AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 200),
                  child: child,
                ),
              ],
            );
          },
          errorBuilder: (context, error, stackTrace) =>
              InitialsAvatar(name: name, diameter: diameter),
        ),
      ),
    );
  }
}
