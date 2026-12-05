import 'package:flutter/material.dart';

import '../../../core/const/app_colors.dart';

/// The app-wide placeholder shown wherever a user has no profile photo:
/// a solid circle in [AppColors.statusBlue] carrying their initials in
/// white, replacing the old grey-circle-with-a-generic-icon fallback.
///
/// Sized purely by [diameter] so every call site (a 32px app bar avatar,
/// a 60px header avatar, a 120px profile-page avatar, ...) can drop this
/// in without also hand-tuning a font size.
class InitialsAvatar extends StatelessWidget {
  /// Name the initials are derived from.
  final String? name;
  /// Diameter of the circle; the font size is 40% of it.
  final double diameter;
  /// Circle colour; defaults to [AppColors.statusBlue].
  final Color? background;
  /// Colour of the initials.
  final Color foreground;

  const InitialsAvatar({
    super.key,
    required this.name,
    this.diameter = 40,
    this.background,
    this.foreground = Colors.white,
  });

  /// First letter of the first two words (e.g. "John Doe" -> "JD"), or just
  /// the first letter for a single-word name (e.g. "Administrator" -> "A").
  static String initialsFor(String? name) {
    final parts = (name ?? '').trim().split(RegExp(r'\s+'))
      ..removeWhere((p) => p.isEmpty);
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }

  /// Builds the circle with the initials of [name].
  @override
  Widget build(BuildContext context) {
    return Container(
      width: diameter,
      height: diameter,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: background ?? AppColors.statusBlue,
      ),
      child: Text(
        initialsFor(name),
        style: TextStyle(
          color: foreground,
          fontWeight: FontWeight.w600,
          fontSize: diameter * 0.4,
        ),
      ),
    );
  }
}
