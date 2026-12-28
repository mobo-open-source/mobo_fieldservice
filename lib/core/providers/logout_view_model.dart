import 'package:flutter/material.dart';

import 'package:provider/provider.dart';
import '../services/session_service.dart';
import '../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../shared/widgets/dialogs/common_dialog.dart';
import '../../shared/widgets/loaders/loading_widget.dart';
import '../../app/app_entry.dart';
import '../routing/page_transition.dart';
import '../../features/dashboard/provider/check_in_provider.dart';
import '../../features/dashboard/provider/task_stats_provider.dart';
import '../../features/dashboard/provider/dashboard_task_provider.dart';
import '../../features/tasks/provider/task_provider.dart';
import '../../features/shifts/provider/shift_list_provider.dart';
import '../../features/employee/provider/employee_provider.dart';
import '../../features/map/provider/map_provider.dart';
import '../../features/timesheet/provider/timesheet_list_provider.dart';
import '../../features/dashboard/provider/timesheet_provider.dart';
import '../../features/profile/providers/profile_provider.dart';
import '../../features/settings/providers/settings_provider.dart';

/// Drives the logout flow: confirmation, progress dialog, state reset and return to the root screen.
class LogoutViewModel extends ChangeNotifier {
  /// Asks the user to confirm and, if they agree, logs them out.
  Future<void> confirmLogout(BuildContext context) async {
    final confirmed = await CommonDialog.confirm(
      context,
      title: 'Confirm Logout',
      message: 'Are you sure you want to log out? Your session will be ended.',
      confirmText: 'Log Out',
      cancelText: 'Cancel',
    );

    if (confirmed == true && context.mounted) {
      await _performLogout(context);
    }
  }

  /// Resets every feature provider, which stops the running timer and its
  /// notification: what a signed-out account leaves behind.
  static void resetAccountState(BuildContext context) {
    context.read<TimesheetProvider>().reset();
    context.read<DashboardTaskProvider>().reset();
    context.read<TaskProvider>().reset();
    context.read<ShiftListProvider>().reset();
    context.read<AssigneeProvider>().reset();
    context.read<TimesheetListProvider>().reset();
    context.read<TaskStatsProvider>().reset();
    context.read<CheckInProvider>().reset();
    context.read<MapProvider>().reset();
    context.read<ProfileProvider>().resetState();
  }

  /// Shows a progress dialog, ends the session, resets every feature provider, then replaces the
  /// navigation stack with [AppEntry] so it can pick the next screen.
  Future<void> _performLogout(BuildContext context) async {
    // Matches mobo_barcode's logout dialog exactly (LogoutViewModel in that
    // app) — a bespoke dialog rather than the shared LoadingDialog, so its
    // look is intentionally independent of that widget's other callers.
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

    // Small delay to let the dialog render smoothly
    await Future.delayed(const Duration(milliseconds: 900));

    // Perform logout using SessionService
    await context.read<SessionService>().logout();

    // Reset all feature providers and bottom nav tab
    if (context.mounted) resetAccountState(context);

    // Close dialog
    if (dialogContext != null && dialogContext!.mounted) {
      Navigator.of(dialogContext!).pop();
    }

    // Navigate to AppEntry (root decides next screen based on session state)
    if (context.mounted) {
      Navigator.pushAndRemoveUntil(
        context,
        dynamicRoute(context, const AppEntry()),
        (route) => false,
      );
      CustomSnackbar.showSuccess(context, 'Logged out successfully');
    }
  }
}
