import 'package:flutter/material.dart';
import 'package:mobo_feild_service/shared/helper/timer_switch.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

import '../services/timesheet_service.dart';
import '../provider/timesheet_provider.dart';
import '../../../shared/widgets/dialogs/confirm_discard_dialog.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/timer_container.dart';
import '../../../core/services/timesheet_availability_service.dart';
import '../../map/provider/map_provider.dart';
import 'project_picker_sheet.dart';
import 'timesheet_entry_sheet.dart';
import '../../timesheet/provider/timesheet_list_provider.dart';

class TimerWidget extends StatefulWidget {
  const TimerWidget({super.key});

  @override
  State<TimerWidget> createState() => _TimerWidgetState();
}

class _TimerWidgetState extends State<TimerWidget> {
  bool _isStarting = false;
  final _service = TimesheetService();

  @override
  void initState() {
    super.initState();
    TimesheetAvailabilityService.isAvailable();
  }

  Future<void> _onStart(TimesheetProvider timerProv) async {
    final task = await ProjectPickerSheet.show(context);
    if (task == null || !mounted) return;

    setState(() => _isStarting = true);

    // Another timer is running: ask whether to save or discard it first.
    if (!await TimerSwitch.resolve(context, timerProv, newTaskId: task.id)) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    final timesheetId = await _service.startTimer(task.id);
    if (!mounted) return;

    if (timesheetId == null) {
      setState(() => _isStarting = false);
      final message =
          TimesheetService.lastError ??
          'Could not start timer. Please try again.';
      if (TimesheetService.lastErrorIsInfo) {
        CustomSnackbar.showInfo(context, message);
      } else {
        CustomSnackbar.showError(context, message);
      }
      return;
    }

    timerProv.startGlobalTimer(task, timesheetId);
    final note = await TimesheetService.noTaskLinkNote();
    setState(() => _isStarting = false);
    if (mounted) {
      CustomSnackbar.showSuccess(
        context,
        note == null
            ? 'Timer started on "${task.name}"'
            : 'Timer started on "${task.name}". $note',
      );
    }
  }

  void _onPause(TimesheetProvider timerProv) {
    timerProv.pauseGlobalTimer();
  }

  void _onResume(TimesheetProvider timerProv) {
    timerProv.resumeGlobalTimer();
  }

  Future<void> _onStop(TimesheetProvider timerProv) async {
    final task = timerProv.activeTask!;
    final timesheetId = timerProv.activeTimesheetId!;
    final elapsed = timerProv.activeElapsed;

    timerProv.pauseGlobalTimer();

    if (!mounted) return;

    final saved = await TimesheetEntrySheet.show(
      context,
      task: task,
      timesheetId: timesheetId,
      elapsed: elapsed,
    );

    // Whether saved or cancelled, TimesheetEntrySheet has already resolved
    // the timer itself (cleared it on a successful save, resumed it
    // otherwise) tied to the dialog's own closing — not to this screen
    // still being mounted afterward. Only the UI-only follow-up for a
    // successful save is left to do here.
    if (!mounted) return;

    if (saved) {
      context.read<TimesheetListProvider>().refresh();
    }
  }

  Future<void> _onDiscard(TimesheetProvider timerProv) async {
    final confirmed = await ConfirmDiscardDialog.show(
      context,
      title: 'Discard Timer?',
      message:
          'This will permanently discard the running timer and all recorded time. This action cannot be undone.',
      cancelLabel: 'Cancel',
      discardLabel: 'Discard',
    );
    if (confirmed != true || !mounted) return;

    final taskId = timerProv.activeTaskId;
    final timesheetId = timerProv.activeTimesheetId;
    timerProv.clearGlobalTimer();

    if (taskId != null && timesheetId != null) {
      await timerProv.cancelTimer(timesheetId: timesheetId, taskId: taskId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final timerProv = context.watch<TimesheetProvider>();

    if (!timerProv.isTimerRunning) {
      /// Neither option has anywhere to log time against when Timesheets
      /// aren't available on this server (module not installed, or no
      /// Field Service project configured) -- the whole section is hidden
      /// rather than left showing options that would just fail once
      /// tapped.
      return ValueListenableBuilder<bool>(
        valueListenable: TimesheetAvailabilityService.availableNotifier,
        builder: (context, timesheetAvailable, _) {
          if (!timesheetAvailable) return const SizedBox.shrink();

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Work Management',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 14),
              _WorkManagementCard(
                isDark: isDark,
                icon: HugeIcons.strokeRoundedPlay,
                iconColor: primaryColor,
                title: 'Start Timer',
                subtitle:
                    'Start tracking time for your current project or task',
                loading: _isStarting,
                onTap: () => _onStart(timerProv),
              ),
              const SizedBox(height: 12),
              _WorkManagementCard(
                isDark: isDark,
                icon: HugeIcons.strokeRoundedClipboard,
                iconColor: AppColors.taskPlanned,
                title: 'Log Hours',
                subtitle: 'Manually record hours you worked earlier',
                loading: false,
                onTap: () => context.read<MapProvider>().setActiveHomeTab(4),
              ),
              const SizedBox(height: 12),
            ],
          );
        },
      );
    }

    final activeTask = timerProv.activeTask;
    final projectName = activeTask?.projectName.isNotEmpty == true
        ? activeTask!.projectName
        : (activeTask?.name ?? 'Active Timer');
    final taskName = activeTask != null && activeTask.projectName.isNotEmpty
        ? activeTask.name
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Work Management',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 14),
        TimerContainer(
          projectName: projectName,
          taskName: taskName,
          elapsed: timerProv.activeElapsed,
          isRunning: !timerProv.isTimerPaused,
          isPaused: timerProv.isTimerPaused,
          isDark: isDark,
          onTogglePlayPause: () => timerProv.isTimerPaused
              ? _onResume(timerProv)
              : _onPause(timerProv),
          onDiscard: () => _onDiscard(timerProv),
          onSave: () => _onStop(timerProv),
        ),
        const SizedBox(height: 12),
        _WorkManagementCard(
          isDark: isDark,
          icon: HugeIcons.strokeRoundedClipboard,
          iconColor: AppColors.taskPlanned,
          title: 'Log Hours',
          subtitle: 'Manually record hours you worked earlier',
          loading: false,
          onTap: () => context.read<MapProvider>().setActiveHomeTab(4),
        ),
        const SizedBox(height: 12),
        _WorkManagementCard(
          isDark: isDark,
          icon: HugeIcons.strokeRoundedClipboard,
          iconColor: AppColors.statusBlue,
          title: 'View Tasks',
          subtitle: 'View and manage all your assigned tasks',
          loading: false,
          onTap: () {},
        ),
      ],
    );
  }
}

/// ─── Work Management Card ───────────────────────────────────────────────────

class _WorkManagementCard extends StatelessWidget {
  final bool isDark;
  final List<List<dynamic>> icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool loading;
  final VoidCallback onTap;

  const _WorkManagementCard({
    required this.isDark,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.loading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: isDark ? AppColors.cardDark : Colors.white,
          borderRadius: BorderRadius.circular(14),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: HugeIcon(icon: icon, size: 24, color: iconColor),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                  ),
                ],
              ),
            ),
            if (loading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: iconColor,
                  strokeWidth: 2,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
