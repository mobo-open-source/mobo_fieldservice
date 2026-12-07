import '../../../shared/widgets/avatars/profile_avatar.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

import '../../../shared/widgets/avatars/initials_avatar.dart';

/// Primary-coloured banner at the top of the profile screen showing the user's
/// avatar, name and email.
///
/// When [onTap] is provided the whole card becomes tappable and shows a trailing
/// chevron; an optional camera badge on the avatar triggers [onCameraPressed].
class ProfileHeaderCard extends StatelessWidget {
  /// Display name shown in bold (up to two lines) and used for the initials fallback.
  final String name;
  /// Email address shown under the name; hidden when empty.
  final String email;
  /// Optional job title. Accepted for callers but not currently rendered.
  final String? jobFunction;
  /// Raw image bytes of the profile photo, or null to show initials.
  final Uint8List? avatar;
  /// Called when the camera badge on the avatar is tapped.
  final VoidCallback? onCameraPressed;
  /// Called when the card is tapped; also controls whether the trailing chevron is shown.
  final VoidCallback? onTap;
  /// Whether the camera badge may be displayed (it also needs [onCameraPressed]).
  final bool showCameraButton;

  /// Shows a shimmer circle in place of the photo (e.g. while a new photo
  /// is being uploaded).
  final bool isAvatarLoading;

  const ProfileHeaderCard({
    super.key,
    required this.name,
    required this.email,
    this.jobFunction,
    this.avatar,
    this.onCameraPressed,
    this.onTap,
    this.showCameraButton = true,
    this.isAvatarLoading = false,
  });

  /// Builds the rounded banner with avatar, optional camera badge, name, email and
  /// chevron, wrapped in a [GestureDetector] only when [onTap] is set.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final Widget photoWidget = ProfileAvatar(
      bytes: avatar,
      name: name,
      diameter: 60,
      isLoading: isAvatarLoading,
      onColoredSurface: true,
    );

    final content = Container(
      margin: const EdgeInsets.all(20),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.primaryColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Stack(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3),
                    width: 2,
                  ),
                ),
                child: ClipOval(child: photoWidget),
              ),
              if (showCameraButton && onCameraPressed != null)
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: InkWell(
                    onTap: onCameraPressed,
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: AppColors.success,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                      child: const HugeIcon(
                        icon: HugeIcons.strokeRoundedCamera02,
                        color: Colors.white,
                        size: 12,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                if (email.isNotEmpty)
                  Text(
                    email,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          if (onTap != null)
            Icon(
              Icons.arrow_forward_ios,
              color: Colors.white.withValues(alpha: 0.7),
              size: 16,
            ),
        ],
      ),
    );

    if (onTap != null) {
      return GestureDetector(onTap: onTap, child: content);
    }

    return content;
  }
}
