import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../core/const/app_colors.dart';
import '../../core/const/timer_rules.dart';
import '../../features/dashboard/provider/timesheet_provider.dart';
import '../../features/timesheet/provider/timesheet_list_provider.dart';
import '../widgets/snackbars/custom_snackbar.dart';

/// What the user chose to do with a running timer before starting another.
enum TimerSwitchChoice { saveAndSwitch, discardAndSwitch, cancel }

/// Handles starting a timer while a different one is still running: asks the
/// user what to do with the running one, then does exactly that.
class TimerSwitch {
  const TimerSwitch._();

  /// Formats [d] as `HH:MM:SS`.
  static String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  /// Returns today's date as e.g. `Feb 3, 2025`.
  static String _today() {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final d = DateTime.now();
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  /// Returns true when it is safe to start a timer on [newTaskId] -- either
  /// nothing else was running, or the running timer was saved / discarded as
  /// the user chose. Returns false (and leaves the running timer untouched)
  /// if the user cancelled or saving failed.
  static Future<bool> resolve(
    BuildContext context,
    TimesheetProvider tp, {
    required int newTaskId,
    // Odoo 20: [newTaskId] is a shift (the Shift details page).
    bool newIsShift = false,
  }) async {
    if (!tp.isTimerRunning) return true;
    if (tp.isRunningOn(newTaskId, shift: newIsShift)) {
      // Starting again would overwrite the running timer and lose its time.
      CustomSnackbar.showInfo(
        context,
        'A timer is already running on this task.',
      );
      return false;
    }

    final otherName = tp.activeTask?.name ?? 'another task';
    final choice = await showDialog<TimerSwitchChoice>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SwitchDialog(
        taskName: otherName,
        elapsed: _fmt(tp.activeElapsed),
      ),
    );
    if (choice == null || choice == TimerSwitchChoice.cancel) return false;
    if (!context.mounted) return false;

    // Snapshot the running timer now: nothing below may use stale state.
    final otherId = tp.activeTaskId;
    final timesheetId = tp.activeTimesheetId;
    final elapsed = tp.activeElapsed;
    if (otherId == null || timesheetId == null) {
      tp.clearGlobalTimer();
      return true;
    }
    final list = context.read<TimesheetListProvider>();

    if (choice == TimerSwitchChoice.discardAndSwitch) {
      tp.clearGlobalTimer();
      await tp.cancelTimer(timesheetId: timesheetId, taskId: otherId);
      return true;
    }

    // Save & switch. A shift's time is described by the day (its own
    // name is the shift's), a task's as completed work.
    final onShift = tp.activeTask?.isShift ?? false;

    // Under a minute is saved as one minute.
    final toSave = minimumTimesheet(elapsed);
    final ok = await tp.stopTimer(
      taskId: otherId,
      timesheetId: timesheetId,
      elapsed: toSave,
      description: onShift ? 'Field Service: ${_today()}' : 'Completed: $otherName',
    );
    if (!ok) {
      if (context.mounted) {
        CustomSnackbar.showError(
          context,
          tp.error ?? 'Could not save the running timer. It was not switched.',
        );
      }
      return false;
    }
    tp.clearGlobalTimer();
    list.refresh();
    if (context.mounted) {
      CustomSnackbar.showSuccess(context, 'Timesheet saved for "$otherName"');
    }
    return true;
  }
}

/// Dialog shown when a timer is already running, offering to save and switch,
/// discard and switch, or cancel. Pops with a [TimerSwitchChoice].
class _SwitchDialog extends StatelessWidget {
  final String taskName;
  final String elapsed;
  const _SwitchDialog({required this.taskName, required this.elapsed});

  /// Builds the dialog with the running task's name, its elapsed time and the
  /// three actions.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = isDark ? Colors.white : Colors.black87;
    final muted = isDark ? Colors.white60 : Colors.black54;

    Widget button(
      String label,
      TimerSwitchChoice choice, {
      required Color color,
      bool filled = false,
    }) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: filled
            ? ElevatedButton(
                onPressed: () => Navigator.pop(context, choice),
                style: ElevatedButton.styleFrom(
                  backgroundColor: color,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(label),
              )
            : OutlinedButton(
                onPressed: () => Navigator.pop(context, choice),
                style: OutlinedButton.styleFrom(
                  foregroundColor: color,
                  side: BorderSide(color: color.withValues(alpha: 0.7), width: 1.3),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(label),
              ),
      );
    }

    return Dialog(
      backgroundColor: isDark ? AppColors.cardDark : Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: primaryColor.withValues(alpha: 0.12),
                ),
                child: const Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedTimer02,
                    color: primaryColor,
                    size: 26,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Timer already running',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: fg),
            ),
            const SizedBox(height: 8),
            Text(
              'A timer is running on "$taskName" ($elapsed). '
              'What should happen to it before you start this one?',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, height: 1.4, color: muted),
            ),
            const SizedBox(height: 20),
            button(
              'Save & switch',
              TimerSwitchChoice.saveAndSwitch,
              color: primaryColor,
              filled: true,
            ),
            const SizedBox(height: 10),
            button(
              'Discard & switch',
              TimerSwitchChoice.discardAndSwitch,
              color: AppColors.statusRed,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.pop(context, TimerSwitchChoice.cancel),
              child: Text(
                'Cancel',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
