

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/settings_provider.dart';
import '../../../core/theme/theme_provider.dart';
import '../../../core/services/biometric_service.dart';
import '../../../core/services/session_service.dart';
import '../../login/services/odoo_server_database.dart';
import '../../../shared/widgets/section_card.dart';
import '../widgets/switch_tile.dart';
import '../widgets/odoo_dropdown_tile.dart';
import '../../../shared/widgets/action_tile.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/models/appsession.dart';
import 'in_app_web_page.dart';
import 'odoo_web_screen.dart';
import '../../../core/services/biometric_context_service.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../shared/widgets/loaders/loading_widget.dart';
import '../../../app/app_entry.dart';
import '../../../core/routing/page_transition.dart';

/// Settings page with appearance (dark mode), security (biometric app lock),
/// language and region (read-only values managed in Odoo), account links,
/// help and support links, an About section and cache handling.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// State for [SettingsScreen]; owns biometric status and the cache/logout flows.
class _SettingsScreenState extends State<SettingsScreen> {
  /// True while a cache clear is running.
  bool _isLoading = false;
  /// Counter bumped after the cache is cleared so dependent UI can refresh.
  int _cacheUpdateKey = 0;

  /// Biometric authentication state
  bool _isBiometricEnabled = false;
  /// Whether the device supports and has enrolled biometric authentication.
  bool _isBiometricAvailable = false;
  /// Human-readable biometric status shown as the App Lock subtitle.
  String _authStatusDescription = 'Checking authentication status...';

  /// Starts loading the settings provider data and the biometric status.
  @override
  void initState() {
    super.initState();
    _initializeSettings();
    _loadBiometricSettings();
  }

  /// Initializes [SettingsProvider], loading stored settings and refreshing the
  /// language, currency and timezone lists.
  Future<void> _initializeSettings() async {
    final settingsProvider = context.read<SettingsProvider>();
    await settingsProvider.initialize();
  }

  /// Reads whether biometrics are enabled and available, and updates the App Lock
  /// state and its description. Errors are ignored.
  Future<void> _loadBiometricSettings() async {
    try {
      final isEnabled = await BiometricService.isBiometricEnabled();
      final isAvailable = await BiometricService.isBiometricAvailable();
      final description = isAvailable
          ? (isEnabled
                ? 'Biometric authentication is enabled'
                : 'Biometric authentication is available but disabled')
          : 'Biometric authentication is not available on this device';

      if (mounted) {
        setState(() {
          _isBiometricEnabled = isEnabled;
          _isBiometricAvailable = isAvailable;
          _authStatusDescription = description;
        });
      }
    } catch (e) {
    }
  }

  /// Enables or disables biometric app lock.
  ///
  /// Enabling first requires a successful biometric prompt so the user cannot lock
  /// themselves out; on failure the specific reason is shown and nothing is
  /// saved. The result is persisted through `BiometricService`, the status is
  /// reloaded and a snackbar reports the outcome.
  Future<void> _toggleBiometric(bool enabled) async {
    try {
      if (enabled) {
        // Test authentication before enabling
        final result = await BiometricService.authenticateWithBiometrics(
          reason: 'Authenticate to enable biometric login',
        );
        if (!result.success) {
          if (mounted) {
            // Shows the specific reason (e.g. "No biometric credentials
            // enrolled. Please set up biometric authentication in your
            // device settings") instead of the old generic "not enabled"
            // message, which was actively misleading on a device that
            // supports biometrics but simply has nothing enrolled yet.
            CustomSnackbar.showError(
              context,
              result.errorMessage ??
                  'Authentication failed. Biometric authentication not enabled.',
            );
          }
          return;
        }
      }

      await BiometricService.setBiometricEnabled(enabled);
      await _loadBiometricSettings(); // Refresh status

      if (mounted) {
        if (enabled) {
          CustomSnackbar.showSuccess(
            context,
            'Biometric authentication enabled successfully',
          );
        } else {
          CustomSnackbar.showInfo(context, 'Biometric authentication disabled');
        }
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          'Failed to ${enabled ? 'enable' : 'disable'} biometric authentication: $e',
        );
      }
    }
  }

  /// Asks the user to confirm clearing cached data, or tells them there is nothing
  /// to clear when the reported cache size is zero.
  ///
  /// After confirmation it shows a short busy state and a success message; the
  /// placeholder for clearing provider caches is currently empty.
  Future<void> _clearCache() async {
    final settingsProvider = context.read<SettingsProvider>();
    final bool hasDataToClear = (settingsProvider.cacheSize > 0);

    final confirmed = hasDataToClear
        ? await CommonDialog.confirm(
            context,
            title: 'Clear Cache',
            message:
                'This will clear ${settingsProvider.cacheSize.toStringAsFixed(1)} MB of temporary data and reset all cached data. This action cannot be undone. Are you sure you want to continue?',
            confirmText: 'Clear Cache',
            cancelText: 'Cancel',
            destructive: true,
            icon: HugeIcons.strokeRoundedDelete02,
          )
        : await showDialog<bool>(
            context: context,
            builder: (ctx) => CommonDialog(
              title: 'Nothing to Clear',
              message: 'No cached data to clear right now.',
              icon: HugeIcons.strokeRoundedDelete02,
              primaryLabel: 'OK',
              onPrimary: () => Navigator.of(ctx).pop(false),
            ),
          );

    if (confirmed != true || !hasDataToClear) return;

    setState(() => _isLoading = true);

    try {
      // Clear all provider caches


      await Future.delayed(const Duration(milliseconds: 100));

      if (mounted) {
        setState(() => _cacheUpdateKey++);
        CustomSnackbar.showSuccess(context, 'Cache cleared successfully');
      }
    } catch (e) {
      if (mounted) {
        CustomSnackbar.showError(context, 'Failed to clear cache: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  /// Logs the user out while showing a non-dismissible "Logging out..." dialog.
  ///
  /// Marks the operation as an account operation so no biometric prompt appears,
  /// ends the Odoo session, wipes all `SharedPreferences`, closes the dialog and
  /// replaces the navigation stack with the server setup screen, followed by a
  /// success snackbar. Failures close the dialog and show an error.
  Future<void> _performLogout(BuildContext context) async {
    // Matches mobo_barcode's logout dialog exactly (LogoutViewModel in that
    // app) — a bespoke dialog rather than the shared LoadingDialog.
    BuildContext? dialogContext;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogContext = ctx;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final color = isDark
            ? Colors.white
            : Theme.of(context).colorScheme.primary;
        return PopScope(
          canPop: false,
          child: Dialog(
            backgroundColor: isDark ? Colors.grey[900] : Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            elevation: 8,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.08),
                      shape: BoxShape.circle,
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Builder(
                      builder: (_) {
                        final reduceMotion =
                            context.read<SettingsProvider>().reduceMotion;
                        if (reduceMotion) {
                          return Icon(
                            Icons.hourglass_empty_rounded,
                            color: color,
                            size: 50,
                          );
                        }
                        return LoadingWidget(
                          size: 50,
                          color: color,
                          variant: LoadingVariant.staggeredDots,
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Logging out...',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Please wait while we process your request.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: isDark ? Colors.grey[300] : Colors.grey[700],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    await Future.delayed(const Duration(milliseconds: 500));

    try {
      // Mark as account operation to prevent biometric prompt
      final biometricContext = BiometricContextService();
      biometricContext.startAccountOperation('logout');

      // Ends the session and removes every saved account, password and
      // session id from secure storage (clearing preferences alone left
      // them behind on the device).
      await SessionService.instance.logout();

      // Clear all preferences but the database last signed into per server
      final prefs = await SharedPreferences.getInstance();
      await OdooServerDatabase.clearPreferencesKeepingDatabases(prefs);

      // Finish autofill context
      await Future.delayed(const Duration(milliseconds: 100));

      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop(); // Close loading dialog
      }

      if (context.mounted) {
        // The app root decides the next screen from the (now empty) session.
        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(context, const AppEntry()),
          (route) => false,
        );
        // Align with sales_app1 feedback timing
        Future.delayed(const Duration(milliseconds: 150), () {
          if (context.mounted) {
            CustomSnackbar.showSuccess(context, 'Logged out successfully');
          }
        });
      }
    } catch (e) {
      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop(); // Close loading dialog
      }
      if (context.mounted) {
        CustomSnackbar.showError(context, 'Logout failed: $e');
      }
    }
  }

  /// Shows a destructive confirmation dialog and performs the logout if accepted.
  Future<void> _showLogoutDialog(BuildContext context) async {
    final confirmed = await CommonDialog.confirm(
      context,
      title: 'Confirm Logout',
      message: 'Are you sure you want to log out? Your session will be ended.',
      confirmText: 'Log Out',
      cancelText: 'Cancel',
      destructive: true,
      icon: HugeIcons.strokeRoundedLogout01,
    );

    if (confirmed == true && context.mounted) {
      await _performLogout(context);
    }
  }

  /// Builds the About section: website, contact e-mail, a store link for the
  /// current platform and social media buttons.
  Widget _buildAboutContent(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textPrimary = isDark ? Colors.white : Colors.black87;
    final textSecondary = isDark ? Colors.grey[400] : Colors.grey[600];

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        children: [
          ActionTile(
            title: 'Visit Website',
            subtitle: 'www.cybrosys.com',
            icon: HugeIcons.strokeRoundedGlobe02,
            onTap: () => _launchUrlSmart(
              'https://www.cybrosys.com/',
              title: 'Our Website',
            ),
          ),
          ActionTile(
            title: 'Contact Us',
            subtitle: 'info@cybrosys.com',
            icon: HugeIcons.strokeRoundedMail01,
            onTap: () => _launchUrlSmart('mailto:info@cybrosys.com'),
          ),
          if (Theme.of(context).platform == TargetPlatform.android)
            ActionTile(
              title: 'More Apps',
              subtitle: 'View our other apps on Play Store',
              icon: HugeIcons.strokeRoundedPlayStore,
              onTap: () => _launchUrlSmart(
                'https://play.google.com/store/apps/dev?id=7163004064816759344&pli=1',
                title: 'Play Store',
              ),
            ),
          if (Theme.of(context).platform == TargetPlatform.iOS)
            ActionTile(
              title: 'More Apps',
              subtitle: 'View our other apps on App Store',
              icon: HugeIcons.strokeRoundedAppStore,
              onTap: () => _launchUrlSmart(
                'https://apps.apple.com/in/developer/cybrosys-technologies/id1805306445',
                title: 'App Store',
              ),
            ),
          const SizedBox(height: 16),
          Divider(color: isDark ? Colors.grey[800] : Colors.grey[200]),
          const SizedBox(height: 16),
          Text(
            'Follow Us',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildSocialButton(
                context,
                'assets/images/social/facebook.png',
                const Color(0xFF1877F2),
                'Facebook',
                () => _launchUrlSmart(
                  'https://www.facebook.com/cybrosystechnologies',
                  title: 'Facebook',
                ),
              ),
              _buildSocialButton(
                context,
                'assets/images/social/linkedin.png',
                const Color(0xFF0077B5),
                'LinkedIn',
                () => _launchUrlSmart(
                  'https://www.linkedin.com/company/cybrosys/',
                  title: 'LinkedIn',
                ),
              ),
              _buildSocialButton(
                context,
                'assets/images/social/instagram.png',
                const Color(0xFFE4405F),
                'Instagram',
                () => _launchUrlSmart(
                  'https://www.instagram.com/cybrosystech/',
                  title: 'Instagram',
                ),
              ),
              _buildSocialButton(
                context,
                'assets/images/social/youtube.png',
                const Color(0xFFFF0000),
                'YouTube',
                () => _launchUrlSmart(
                  'https://www.youtube.com/channel/UCKjWLm7iCyOYINVspCSanjg',
                  title: 'YouTube',
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            '© ${DateTime.now().year} Cybrosys Technologies',
            style: TextStyle(fontSize: 12, color: textSecondary),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// Opens a page of the signed-in user's own Odoo inside the app, already
  /// logged in and in the company that is active here.
  Future<void> _openOdooPage({
    required String title,
    required String Function(AppSessionData session) link,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (!mounted) return;
    if (session == null || session.serverUrl.isEmpty) {
      CustomSnackbar.showError(context, 'No server URL configured');
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OdooWebScreen(
          url: link(session),
          title: title,
          sessionId: session.odooSession.id,
          companyId: session.companyId,
        ),
      ),
    );
  }

  /// Opens a web page inside the app (Documentation, Support, Help Center):
  /// it works on every device, with or without a browser.
  Future<void> _openInApp(String url, {String? title}) async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => InAppWebPage(url: url, title: title ?? 'Web Page'),
      ),
    );
  }

  /// Opens a link: a web address in the device's browser or the app it
  /// belongs to (Play Store, Instagram...) when there is one, and in the
  /// app's own web page when there isn't -- an emulator, or a device with no
  /// browser, used to answer "No app available to open this link". E-mail
  /// and phone links go to their app, and say so when the device has none.
  Future<void> _launchUrlSmart(String url, {String? title}) async {
    final uri = Uri.tryParse(url);
    if (uri == null) {
      CustomSnackbar.showError(context, 'This link is not valid.');
      return;
    }
    if (AppLinks.isWeb(uri)) {
      try {
        if (await canLaunchUrl(uri) &&
            await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return;
        }
      } catch (_) {
        // Falls through to the in-app page.
      }
      await _openInApp(url, title: title);
      return;
    }
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Reported below.
    }
    if (!mounted) return;
    CustomSnackbar.showError(context, AppLinks.failureMessage(uri));
  }

  /// Builds a tappable social icon with a coloured underline and calls [onPressed]
  /// when tapped. [label] names the network but is not displayed.
  Widget _buildSocialButton(
    BuildContext context,
    String imagePath,
    Color underlineColor,
    String label,
    VoidCallback onPressed,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onPressed,
          child: Container(
            width: 46,
            height: 46,
            padding: const EdgeInsets.all(12),
            child: Image.asset(
              imagePath,
              width: 24,
              height: 24,
              fit: BoxFit.contain,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: 48,
          height: 3,
          decoration: BoxDecoration(
            color: underlineColor,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
      ],
    );
  }

  /// Builds the settings list inside section cards, wired to [SettingsProvider] and
  /// `ThemeProvider`.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backgroundColor = isDark ? Colors.grey[900]! : Colors.grey[50]!;

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: AppBar(
        forceMaterialTransparency: true,
        title: Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).pop(),
          icon: HugeIcon(
            icon:
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
      body: SafeArea(top: false, child: Consumer<SettingsProvider>(
        builder: (context, settingsProvider, child) {
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SectionCard(
                title: 'Appearance',
                icon: HugeIcons.strokeRoundedPaintBoard,
                children: [
                  Consumer<ThemeProvider>(
                    builder: (context, themeProvider, child) {
                      return SwitchTile(
                        title: 'Dark Mode',
                        subtitle: themeProvider.isDarkMode
                            ? 'Dark theme is active'
                            : 'Light theme is active',
                        icon: themeProvider.isDarkMode
                            ? HugeIcons.strokeRoundedMoon02
                            : HugeIcons.strokeRoundedSun03,
                        value: themeProvider.isDarkMode,
                        onChanged: (value) async {
                          await themeProvider.setDarkMode(value);
                          if (mounted) {
                            CustomSnackbar.showSuccess(
                              context,
                              'Theme changed to ${value ? 'dark' : 'light'} mode',
                            );
                          }
                        },
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SectionCard(
                title: 'Security',
                icon: HugeIcons.strokeRoundedSecurity,
                children: [
                  SwitchTile(
                    title: 'App Lock',
                    subtitle: _authStatusDescription,
                    icon: _isBiometricAvailable
                        ? HugeIcons.strokeRoundedFingerprintScan
                        : HugeIcons.strokeRoundedLockPassword,
                    value: _isBiometricEnabled,
                    onChanged: (value) {
                      if (_isBiometricAvailable) {
                        _toggleBiometric(value);
                      } else {
                        CustomSnackbar.showInfo(
                          context,
                          'Biometric authentication not available on this device',
                        );
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Language & Region Section
              SectionCard(
                title: 'Language & Region',
                icon: HugeIcons.strokeRoundedSettings02,
                headerTrailing: IconButton(
                  tooltip: 'Refresh',
                  onPressed: () async {

                  },
                  icon: const Icon(Icons.refresh, size: 18),
                ),
                children: [
                  // Managed in Odoo: shown here, not changed from the app.
                  OdooDropdownTile(
                    readOnly: true,
                    title: 'Language',
                    subtitle: 'Select your preferred language',
                    icon: HugeIcons.strokeRoundedTranslate,
                    selectedValue: "English",
                    options: const [],
                    isLoading: settingsProvider.isLoadingLanguages,
                    displayKey: 'name',
                    valueKey: 'code',
                    lastUpdated: settingsProvider.languagesUpdatedAt,
                  ),
                  OdooDropdownTile(
                    readOnly: true,
                    title: 'Currency',
                    subtitle: 'Default currency for transactions',
                    icon: HugeIcons.strokeRoundedDollar01,
                    selectedValue: settingsProvider.selectedCurrency,
                    options: settingsProvider.availableCurrencies,
                    isLoading: settingsProvider.isLoadingCurrencies,
                    displayKey: 'full_name',
                    valueKey: 'name',
                    lastUpdated: settingsProvider.currenciesUpdatedAt,
                  ),
                  OdooDropdownTile(
                    readOnly: true,
                    title: 'Timezone',
                    subtitle: 'Your local timezone',
                    icon: HugeIcons.strokeRoundedClock01,
                    selectedValue: settingsProvider.selectedTimezone,
                    options: settingsProvider.availableTimezones,
                    isLoading: settingsProvider.isLoadingTimezones,
                    displayKey: 'name',
                    valueKey: 'code',
                    lastUpdated: settingsProvider.timezonesUpdatedAt,
                  ),
                ],
              ),

              const SizedBox(height: 16),
              SectionCard(
                title: 'Account',
                icon: HugeIcons.strokeRoundedUserCircle,
                children: [
                  ActionTile(
                    title: 'My Odoo Account',
                    subtitle: 'Access your Odoo account',
                    icon: HugeIcons.strokeRoundedGlobe02,
                    onTap: () => _openOdooPage(
                      title: 'My Odoo Account',
                      link: (s) => OdooWebLinks.myAccount(
                        s.serverUrl,
                        s.version,
                        userId: s.userId,
                      ),
                    ),
                  ),
                  ActionTile(
                    title: 'Company Profile',
                    subtitle: 'View and edit company information',
                    icon: HugeIcons.strokeRoundedBuilding06,
                    onTap: () => _openOdooPage(
                      title: 'Company Profile',
                      link: (s) => OdooWebLinks.company(
                        s.serverUrl,
                        s.version,
                        companyId: s.companyId,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SectionCard(
                title: 'Help & Support',
                icon: HugeIcons.strokeRoundedCustomerSupport,
                children: [
                  ActionTile(
                    title: 'Documentation',
                    subtitle: 'Guides and resources',
                    icon: HugeIcons.strokeRoundedHelpCircle,
                    onTap: () => _openInApp(
                      'https://www.odoo.com/documentation',
                      title: 'Documentation',
                    ),
                  ),
                  ActionTile(
                    title: 'Support',
                    subtitle: 'Get help from our support team',
                    icon: HugeIcons.strokeRoundedCustomerSupport,
                    onTap: () => _openInApp(
                      'https://www.odoo.com/help',
                      title: 'Support',
                    ),
                  ),
                  ActionTile(
                    title: 'Help Center',
                    subtitle: 'Find answers to common questions',
                    icon: HugeIcons.strokeRoundedQuestion,
                    onTap: () => _openInApp(
                      'https://www.odoo.com/forum/help-1',
                      title: 'Help Center',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SectionCard(
                title: 'About',
                icon: HugeIcons.strokeRoundedBuilding06,
                children: [_buildAboutContent(context)],
              ),
              const SizedBox(height: 16),
            ],
          );
        },
      )),
    );
  }
}
