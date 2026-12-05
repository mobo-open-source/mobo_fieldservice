import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:provider/provider.dart';

import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../provider/check_in_provider.dart';
import 'check_in_shimmer.dart';

/// Dashboard card that shows the user's attendance state and a check-in / check-out button.
///
/// Reads [CheckInProvider]; shows a shimmer while loading and an explanatory
/// message when check-in is unavailable (module missing, no employee record,
/// company not enabled or missing access right).
class CheckInWidget extends StatefulWidget {
  const CheckInWidget({super.key});

  @override
  State<CheckInWidget> createState() => _CheckInWidgetState();
}

/// State of [CheckInWidget]: handles the check-in / check-out tap.
class _CheckInWidgetState extends State<CheckInWidget> {
  /// Toggles attendance through [provider] and reports the outcome in a snackbar.
  ///
  /// Shows the provider's error if there is one, an informational notice when the
  /// server was already in the requested state, or a check-in / check-out
  /// confirmation otherwise.
  Future<void> _handleToggle(
    BuildContext context,
    CheckInProvider provider,
  ) async {
    final wasCheckedIn = provider.isCheckedIn;
    await provider.toggle();
    if (!context.mounted) return;

    if (provider.error != null) {
      CustomSnackbar.showError(context, provider.error!);
    } else if (provider.notice != null) {
      // The server already had this state: say so, calmly.
      CustomSnackbar.showInfo(context, provider.notice!);
      provider.clearNotice();
    } else if (wasCheckedIn) {
      CustomSnackbar.show(
        context: context,
        title: 'Checked Out',
        message: 'You have successfully checked out.',
        type: SnackbarType.info,
      );
    } else {
      CustomSnackbar.show(
        context: context,
        title: 'Checked In',
        message:
            'Welcome! You are now checked in at ${provider.formattedCheckInTime}.',
        type: SnackbarType.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Consumer<CheckInProvider>(
      builder: (context, provider, _) {
        if (provider.isInitializing || provider.isRefreshing) {
          return const CheckInShimmer();
        }

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.cardDark : Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? AppColors.elevatedDark : AppColors.dividerLight,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.06),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              _StatusIcon(isCheckedIn: provider.isCheckedIn, isDark: isDark),
              const SizedBox(width: 14),
              Expanded(
                child: !provider.isAvailable
                    ? const _UnavailableInfo()
                    : provider.companyNotEnabled
                    ? _UnavailableInfo(
                        title: 'Company not enabled',
                        message: provider.employeeCompanyName == null
                            ? 'The company your employee record belongs to '
                                  'isn\'t enabled. Enable it in the company '
                                  'selector to check in.'
                            : 'Your employee record belongs to '
                                  '${provider.employeeCompanyName}, which isn\'t '
                                  'enabled. Enable it in the company selector '
                                  'to check in.',
                      )
                    : provider.noEmployee
                    ? const _UnavailableInfo(
                        title: 'No employee record',
                        message:
                            'Your user isn\'t linked to an employee record. '
                            'Ask your administrator.',
                      )
                    : !provider.hasAccess
                    ? const _UnavailableInfo(
                        title: 'Check-in not permitted',
                        message:
                            'Your user needs the Attendance "Own attendances" '
                            'access right. Ask your administrator.',
                      )
                    : _StatusInfo(provider: provider, isDark: isDark),
              ),
              if (provider.isAvailable &&
                  provider.hasAccess &&
                  !provider.noEmployee &&
                  !provider.companyNotEnabled)
                _ActionButton(
                  isCheckedIn: provider.isCheckedIn,
                  isLoading: provider.isLoading,
                  onTap: provider.isLoading
                      ? null
                      : () => _handleToggle(context, provider),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Rounded icon tile that shows a check mark when checked in and a login icon otherwise.
class _StatusIcon extends StatelessWidget {
  final bool isCheckedIn;
  final bool isDark;

  const _StatusIcon({required this.isCheckedIn, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: (isDark ? AppColors.elevatedDark : const Color(0xFFF4F4F4)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: HugeIcon(
            icon: isCheckedIn
                ? HugeIcons.strokeRoundedCheckmarkCircle01
                : HugeIcons.strokeRoundedLogin01,
            size: 22,
            color: (isDark ? Colors.grey.shade400 : Colors.grey.shade600),
          ),
        ),
      ],
    );
  }
}

/// Title ("Checked In" / "Checked Out") and subtitle (check-in time or a tap hint) of the card.
class _StatusInfo extends StatelessWidget {
  final CheckInProvider provider;
  final bool isDark;

  const _StatusInfo({required this.provider, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          provider.isCheckedIn ? 'Checked In' : 'Checked Out',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
            letterSpacing: 0.1,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          provider.isCheckedIn
              ? provider.formattedCheckInTime
              : 'Tap to check in',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Colors.grey.shade500,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Pill button that triggers check-in or check-out.
///
/// Shows a loader while [isLoading]; a null [onTap] disables the press.
class _ActionButton extends StatelessWidget {
  final bool isCheckedIn;
  final bool isLoading;
  /// Called when the button is tapped; null while an action is in flight.
  final VoidCallback? onTap;

  const _ActionButton({
    required this.isCheckedIn,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isCheckedIn
        ? (isDark ? Colors.white : Colors.black87)
        : (isDark ? Colors.black87 : Colors.white);

    final backgroundColor = isCheckedIn
        ? Colors.transparent
        : (isLoading
              ? (isDark ? Colors.white70 : Colors.black54)
              : (isDark ? Colors.white : Colors.black));

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(10),
          border: isCheckedIn
              ? Border.all(
                  color: isDark ? Colors.white : Colors.black,
                  width: 0.5,
                )
              : null,
        ),
        child: isLoading
            ? SizedBox(
                width: 68,
                child: Center(
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: MoboLoader(color: textColor),
                  ),
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: isCheckedIn
                        ? HugeIcons.strokeRoundedLogout01
                        : HugeIcons.strokeRoundedLogin01,
                    size: 15,
                    color: textColor,
                  ),
                  const SizedBox(width: 7),
                  Text(
                    isCheckedIn ? 'Check Out' : 'Check In',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      letterSpacing: 0.1,
                      color: textColor,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Shown instead of the check-in details when the server has no Attendance
/// app (`hr_attendance`) — common on Odoo 20 Field Service, which doesn't
/// depend on it. The card stays visible so it's clear why there's no button.
class _UnavailableInfo extends StatelessWidget {
  final String title;
  final String message;
  const _UnavailableInfo({
    this.title = 'Check-in unavailable',
    this.message =
        'The "Attendances" module (hr_attendance) is not installed on this server.',
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          message,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontSize: 11,
            height: 1.35,
            color: Colors.grey.shade500,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
