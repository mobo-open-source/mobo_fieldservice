import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobo_feild_service/features/profile/pages/profile_detail_screen.dart';
import 'package:shimmer/shimmer.dart';
import 'package:provider/provider.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../core/providers/logout_view_model.dart';
import '../providers/profile_provider.dart';
import '../../settings/pages/settings_screen.dart';
import '../../../shared/widgets/connection_status_widget.dart';
import '../widgets/profile_header_card.dart';
import '../widgets/switch_account_widget.dart';
import '../../../shared/widgets/sheets/image_source_action_sheet.dart';
/// "Configuration" screen reachable from the profile entry point.
///
/// Shows the signed-in user's header card (opening the full profile details) and
/// quick actions for settings, switching accounts and logging out. Pull to
/// refresh reloads the profile from Odoo.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

/// State for [ProfileScreen]; triggers the initial profile load and handles avatar picking.
class _ProfileScreenState extends State<ProfileScreen> {
  /// Picker used to choose a new profile picture from the camera or gallery.
  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<ProfileProvider>().initialize();
    });
  }

  /// Picks an image from [source], uploads it as the profile picture and reports the outcome in a snackbar.
  ///
  /// The image is downscaled (max width 600, quality 80) and sent to the provider
  /// as base64.
  Future<void> _pickImageFromSource(ImageSource source) async {
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 80,
        maxWidth: 600,
      );
      if (picked == null || !mounted) return;

      final bytes = await picked.readAsBytes();
      if (!mounted) return;

      final base64Image = base64Encode(bytes);
      await context.read<ProfileProvider>().updateProfileImage(base64Image);

      if (mounted) {
        CustomSnackbar.show(
          context: context,
          title: 'Success',
          message: 'Profile image updated successfully',
          type: SnackbarType.success,
        );
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.show(
          context: context,
          title: 'Error',
          message: 'Failed to update image: $e',
          type: SnackbarType.error,
        );
      }
    }
  }

  /// Opens the camera/gallery chooser, which continues in [_pickImageFromSource].
  void _showImageSourceActionSheet() {
    showImageSourceActionSheet(context, onSourceSelected: _pickImageFromSource);
  }

  /// Builds the screen according to the provider state: shimmer while loading, a connection or error panel when no profile data is available, otherwise the profile header and quick actions.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Configuration',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 22,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 28,
          ),
        ),
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        elevation: 0,
        automaticallyImplyLeading: false,
      ),
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      body: SafeArea(top: false, child: Consumer<ProfileProvider>(
        builder: (context, provider, child) {
          if (provider.isLoading) {
            return _buildLoadingShimmer(isDark);
          }

          if (provider.userData == null) {
            // `serverUnreachable`/the message shown here reflect what
            // `fetchUserProfile()` actually observed (see
            // `ProfileProvider.isConnectivityFailure`), instead of always
            // claiming "Server Unreachable" just because `userData` is
            // still null -- that's equally true while a fetch hasn't
            // completed yet, or when it failed for a real, non-connectivity
            // reason (an access error, an invalid field on this server,
            // etc.), neither of which is an honest "check your internet
            // connection" situation.
            return ConnectionStatusWidget(
              serverUnreachable: provider.isConnectivityFailure,
              customMessage: provider.isConnectivityFailure
                  ? null
                  : _shortenError(provider.error),
              onRetry: () => provider.fetchUserProfile(forceRefresh: true),
            );
          }

          return RefreshIndicator(
            onRefresh: () => provider.fetchUserProfile(forceRefresh: true),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 12),
                  ProfileHeaderCard(
                    name:
                        provider.userData!['name']?.toString() ??
                        'Unknown User',
                    email: provider.normalizeForEdit(
                      provider.userData!['email'],
                    ),
                    jobFunction: provider.normalizeForEdit(
                      provider.userData!['function'],
                    ),
                    avatar: provider.userAvatar,
                    onCameraPressed: _showImageSourceActionSheet,
                    showCameraButton: false, ///Hide camera button for now
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ProfileDetailScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),

                  _buildQuickActionsSection(context),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          );
        },
      )),
    );
  }

  /// Builds the rounded card listing the Settings, Switch Account and Logout rows.
  Widget _buildQuickActionsSection(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardColor = isDark ? Colors.grey[850] : Colors.white;
    final dividerColor = isDark ? Colors.grey[800]! : Colors.grey[200]!;
    final subtitleColor = isDark ? Colors.grey[400]! : Colors.grey[600]!;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            ListTile(
              leading: HugeIcon(
                icon: HugeIcons.strokeRoundedSettings02,
                size: 22,
                color: isDark ? Colors.grey[400]! : Colors.black87,
              ),
              title: Text(
                'Settings',
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black87,
                  fontWeight: FontWeight.normal,
                  fontSize: 16,
                ),
              ),
              subtitle: Text(
                'App preferences and sync options',
                style: TextStyle(color: subtitleColor),
              ),
              trailing: Icon(
                Icons.chevron_right_rounded,
                color: isDark ? Colors.grey[400] : Colors.black54,
              ),
              onTap: () async {
                try {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const SettingsScreen(),
                    ),
                  );
                } catch (_) {}
              },
            ),
            Divider(height: 1, thickness: 1, color: dividerColor, indent: 20, endIndent: 20),
            const SwitchAccountWidget(),
            Divider(height: 1, thickness: 1, color: dividerColor, indent: 20, endIndent: 20),
            Builder(
              builder: (outerCtx) => ChangeNotifierProvider<LogoutViewModel>(
                create: (_) => LogoutViewModel(),
                child: Builder(
                  builder: (ctx) => ListTile(
                    leading: HugeIcon(
                      icon: HugeIcons.strokeRoundedLogout02,
                      size: 22,
                      color: const Color(0xFFD32F2F),
                    ),
                    // Red title in both themes; the description is grey
                    // like every other row's.
                    title: const Text(
                      'Logout',
                      style: TextStyle(
                        color: Color(0xFFD32F2F),
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                    subtitle: Text(
                      'Sign out from this device',
                      style: TextStyle(color: subtitleColor),
                    ),
                    onTap: () => ctx.read<LogoutViewModel>().confirmLogout(ctx),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A raw Odoo server error can be very long -- the human-readable
  /// message is usually followed by a blank line and then a full Python
  /// traceback (`Operation:`/`User:`/`Groups:`/`Traceback (most recent
  /// call last):` ...). Keep only what's actually readable, and cap the
  /// length regardless as a hard backstop so this can never overflow the
  /// error card no matter what a future caught exception looks like.
  /// Returns a short, readable version of [raw], or null when it is empty.
  ///
  /// Keeps the first paragraph only (dropping any trailing traceback) and
  /// truncates it to 220 characters.
  String? _shortenError(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    var message = raw.split('\n\n').first.trim();
    const maxLength = 220;
    if (message.length > maxLength) {
      message = '${message.substring(0, maxLength).trim()}...';
    }
    return message;
  }

  /// Builds the skeleton placeholder (header card and two action rows) shown while the profile loads.
  Widget _buildLoadingShimmer(bool isDark) {
    final shimmerBase = isDark ? Colors.grey[800]! : Colors.grey[300]!;
    final shimmerHighlight = isDark ? Colors.grey[700]! : Colors.grey[100]!;
    final placeholderColor = isDark ? Colors.grey[900]! : Colors.white;
    final cardColor = isDark ? Colors.grey[900] : Colors.white;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Shimmer.fromColors(
        baseColor: shimmerBase,
        highlightColor: shimmerHighlight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header card shimmer
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 16,
                    spreadRadius: 2,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: placeholderColor,
                      border: Border.all(
                        color: isDark ? Colors.grey[800]! : Colors.grey[200]!,
                        width: 2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 18,
                          width: 180,
                          margin: const EdgeInsets.only(bottom: 8),
                          decoration: BoxDecoration(
                            color: placeholderColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        Container(
                          height: 14,
                          width: 160,
                          margin: const EdgeInsets.only(bottom: 6),
                          decoration: BoxDecoration(
                            color: placeholderColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        Container(
                          height: 12,
                          width: 120,
                          decoration: BoxDecoration(
                            color: placeholderColor,
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            // Quick actions shimmer
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.08)
                      : Colors.black.withOpacity(0.06),
                ),
              ),
              child: Column(
                children: List.generate(2, (index) {
                  return Padding(
                    padding: EdgeInsets.only(bottom: index == 1 ? 0 : 16),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: placeholderColor,
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                height: 14,
                                width: 120,
                                margin: const EdgeInsets.only(bottom: 6),
                                decoration: BoxDecoration(
                                  color: placeholderColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              Container(
                                height: 12,
                                width: 180,
                                decoration: BoxDecoration(
                                  color: placeholderColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
