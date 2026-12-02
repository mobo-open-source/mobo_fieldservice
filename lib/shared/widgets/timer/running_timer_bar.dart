import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../features/dashboard/provider/timesheet_provider.dart';
import '../dialogs/confirm_discard_dialog.dart';

/// A small dark chip floating just above the bottom navigation on every tab
/// while a timer exists (same as the Mobo Project app's timer chip): a status
/// dot (Mobo while running, orange while paused), the elapsed time and a
/// pause / resume button — plus a close button that discards the timer while
/// it is paused. Tapping the dot / time opens the task the timer runs on.
/// Nothing is shown when no timer is running.
class RunningTimerBar extends StatelessWidget {
  /// Called with the timer's task id when the dot or time is tapped, to open that task.
  final void Function(int taskId) onOpen;
  const RunningTimerBar({super.key, required this.onOpen});

  /// Translucent dark fill of the chip.
  static const _chipColor = Color(0xE6212121);
  /// Colour of the pause/resume and close icons.
  static const _ink = Colors.white70;

  /// Formats [d] as zero-padded `HH:MM:SS`.
  static String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  /// Same confirm + discard as the dashboard timer card and the task page.
  static Future<void> _discard(
    BuildContext context,
    TimesheetProvider tp,
  ) async {
    final confirmed = await ConfirmDiscardDialog.show(
      context,
      title: 'Discard Timer?',
      message:
          'This will permanently discard the running timer and all recorded time. This action cannot be undone.',
      cancelLabel: 'Cancel',
      discardLabel: 'Discard',
    );
    if (confirmed != true) return;
    final taskId = tp.activeTaskId;
    final timesheetId = tp.activeTimesheetId;
    tp.clearGlobalTimer();
    if (taskId != null && timesheetId != null) {
      await tp.cancelTimer(timesheetId: timesheetId, taskId: taskId);
    }
  }

  /// Builds the chip, rebuilding only when the active task, elapsed time or paused state changes.
  ///
  /// The chip fades and scales in and out as a timer starts or is discarded.
  @override
  Widget build(BuildContext context) {
    return Selector<TimesheetProvider, (int?, Duration, bool)>(
      selector: (_, p) => (
        p.isTimerRunning ? p.activeTaskId : null,
        p.activeElapsed,
        p.isTimerPaused,
      ),
      builder: (context, data, _) {
        final (taskId, elapsed, paused) = data;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.9, end: 1).animate(anim),
              child: child,
            ),
          ),
          child: taskId == null
              ? const SizedBox.shrink(key: ValueKey('no-timer'))
              : _chip(context, taskId, elapsed, paused),
        );
      },
    );
  }

  /// Builds the chip for the running timer: status dot, elapsed time, pause/resume button, and a discard button while paused.
  Widget _chip(BuildContext context, int taskId, Duration elapsed, bool paused) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tp = context.read<TimesheetProvider>();

    return Material(
      key: const ValueKey('timer-chip'),
      color: _chipColor,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        // The chip is as dark as the dark-mode page, so it gets a thin light
        // outline there to stand out; light mode needs none.
        side: isDark
            ? BorderSide(color: Colors.white.withValues(alpha: 0.30))
            : BorderSide.none,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: () => onOpen(taskId),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 7, 8, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: paused ? AppColors.statusOrange : AppColors.primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _fmt(elapsed),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          InkWell(
            onTap: paused ? tp.resumeGlobalTimer : tp.pauseGlobalTimer,
            child: Padding(
              padding: EdgeInsets.fromLTRB(6, 7, paused ? 4 : 12, 7),
              child: Icon(
                paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                color: _ink,
                size: 18,
              ),
            ),
          ),
          if (paused)
            InkWell(
              onTap: () => _discard(context, tp),
              child: const Padding(
                // 20 vs the play icon's 18: the ✕ glyph draws smaller.
                padding: EdgeInsets.fromLTRB(4, 6, 12, 6),
                child: Icon(Icons.close_rounded, color: _ink, size: 20),
              ),
            ),
        ],
      ),
    );
  }
}
