import '../../../shared/widgets/avatars/profile_avatar.dart';
import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

import '../../../shared/widgets/avatars/initials_avatar.dart';
import '../../profile/providers/profile_provider.dart';

/// Dashboard banner greeting the user by name, with their avatar.
///
/// The greeting text and avatar come from [profileProvider].
class GreetingCardWidget extends StatelessWidget {
  /// Source of the greeting, user name and avatar shown on the card.
  final ProfileProvider profileProvider;
  const GreetingCardWidget({super.key, required this.profileProvider});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: primaryColor,
      ),
      child: Padding(
        padding: const EdgeInsets.only(
          left: 15,
          right: 15,
          top: 28,
          bottom: 28,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "${profileProvider.getGreeting()} ${profileProvider.userData?['name']?.toString() ?? 'Unknown User'}!!!",
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    "Manage Your Field Service Efficiently",
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w400,
                      color: Colors.white,
                    ),
                    overflow: TextOverflow.visible,
                  ),
                ],
              ),
            ),
            ProfileAvatar(
              bytes: profileProvider.userAvatar,
              name: profileProvider.userData?['name']?.toString(),
              diameter: 56,
              isLoading:
                  profileProvider.isLoading &&
                  profileProvider.userAvatar == null,
              onColoredSurface: true,
            ),
          ],
        ),
      ),
    );
  }
}
