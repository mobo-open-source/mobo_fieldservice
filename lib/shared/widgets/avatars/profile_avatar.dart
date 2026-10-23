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
  final Uint8List? bytes;
  final String? name;
  final double diameter;
  final bool isLoading;
  final bool onColoredSurface;

  const ProfileAvatar({
    super.key,
    required this.bytes,
    required this.name,
    this.diameter = 40,
    this.isLoading = false,
    this.onColoredSurface = false,
  });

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
