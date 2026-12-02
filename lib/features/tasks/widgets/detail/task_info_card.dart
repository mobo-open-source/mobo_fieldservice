import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobo_feild_service/core/services/planning_fsm_service.dart';
import 'package:provider/provider.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/features/dashboard/model/project_item_model.dart';
import 'package:mobo_feild_service/features/dashboard/widget/timesheet_entry_sheet.dart';
import 'package:mobo_feild_service/features/dashboard/services/timesheet_service.dart';
import 'package:mobo_feild_service/features/dashboard/provider/timesheet_provider.dart';
import 'package:mobo_feild_service/shared/widgets/timer_container.dart';
import 'package:mobo_feild_service/shared/widgets/dialogs/confirm_discard_dialog.dart';

import 'package:mobo_feild_service/core/services/fsm_gateway.dart';
import 'package:mobo_feild_service/shared/helper/contact_launcher.dart';
import 'package:mobo_feild_service/shared/helper/timer_switch.dart';
import 'package:mobo_feild_service/core/const/timer_rules.dart';
import '../../model/task_model.dart';
import '../../services/task_service.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_feild_service/features/timesheet/provider/timesheet_list_provider.dart';

/// Header card of the task detail screen.
/// Shows the task name, stage, assignee, project, customer contact actions and
/// schedule, plus the timer / visit workflow controls. On Odoo 17-19 it offers a
/// Start/Stop timer on the task; on Odoo 20 Planning it drives the visit workflow
/// (Start Visit, Start Work, Stop Work, Finish Task) with photo capture.
class TaskInfoCard extends StatefulWidget {
  /// Task (or, on Odoo 20, the planning shift) the card is about.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Colour used for the stage pill.
  final Color stageColor;
  /// Called after a running timer has been saved as a timesheet entry, so the page can reload hours.
  final VoidCallback? onTimerSaved;

  /// Odoo 20: called after starting the timer also started the visit, so
  /// the page can reload the task's new status.
  final VoidCallback? onVisitStarted;

  /// Odoo 20 without timesheets: the card's own Complete Visit button.
  final VoidCallback? onCompleteVisit;

  /// Set when opened from the running-timer notification: 'stop' or
  /// 'finish'. Runs once, then [onAutoActionHandled] clears it.
  final String? autoAction;
  /// Called once [autoAction] has been consumed, so the page clears it.
  final VoidCallback? onAutoActionHandled;

  /// Renders only the visit workflow (Start Visit / timer / Stop Work /
  /// Finish Task), without the title, customer and schedule above it -- for
  /// a page that shows those itself (the Odoo 20 shift detail).
  final bool actionsOnly;

  const TaskInfoCard({
    super.key,
    required this.task,
    required this.isDark,
    required this.stageColor,
    this.onTimerSaved,
    this.onVisitStarted,
    this.onCompleteVisit,
    this.autoAction,
    this.onAutoActionHandled,
    this.actionsOnly = false,
  });

  @override
  State<TaskInfoCard> createState() => _TaskInfoCardState();
}

/// Odoo 20: this card sits on the Shift details page, and its timer runs
/// on the shift itself (Odoo 17-19: on the task).
bool get _onShift => FsmGateway.isPlanningCached;

/// State for [TaskInfoCard]: drives the timer and visit actions and tracks their progress.
class _TaskInfoCardState extends State<TaskInfoCard> {
  /// True while the Odoo 17-19 timer is being started (shows a spinner on the button).
  bool _isStarting = false;
  /// Service used to start timers on the server.
  final _service = TimesheetService();

  @override
  void initState() {
    super.initState();
    if (widget.autoAction != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runAutoAction());
    }
  }

  /// Starts a server-side timer for this card's record (shift on Odoo 20, task otherwise).
  /// Returns the new timesheet id, or null on failure.
  Future<int?> _startTimerHere() => _onShift
      ? _service.startShiftTimer(widget.task.id)
      : _service.startTimer(widget.task.id);

  /// The user tapped Stop work / Finish task on the timer notification.
  Future<void> _runAutoAction() async {
    final action = widget.autoAction;
    widget.onAutoActionHandled?.call();
    if (action == null || !mounted) return;
    final tp = context.read<TimesheetProvider>();
    if (!(tp.isRunningOn(widget.task.id, shift: _onShift))) {
      CustomSnackbar.showInfo(context, 'No timer is running on this task.');
      return;
    }
    if (FsmGateway.isPlanningCached) {
      await _stopWork(tp, finish: action == 'finish');
    } else {
      await _onStop(tp);
    }
  }

  /// Starts the timer on this task (Odoo 17-19 flow).
  /// First resolves any timer running on another task, then starts the timer on the
  /// server and registers it in [timerProv]; failures are shown in a snackbar.
  Future<void> _onStart(TimesheetProvider timerProv) async {
    setState(() => _isStarting = true);

    // Another task's timer is running: ask whether to save or discard it.
    if (!await TimerSwitch.resolve(
      context,
      timerProv,
      newTaskId: widget.task.id,
      newIsShift: _onShift,
    )) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    final timesheetId = await _startTimerHere();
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

    final projectItem = ProjectItem(
      id: widget.task.id,
      name: widget.task.name,
      projectName: widget.task.projectName,
      stageName: widget.task.stageName,
      isShift: _onShift,
    );

    timerProv.startGlobalTimer(projectItem, timesheetId);
    final note = await TimesheetService.noTaskLinkNote();
    setState(() => _isStarting = false);
    if (mounted) {
      CustomSnackbar.showSuccess(
        context,
        note == null
            ? 'Timer started on "${widget.task.name}"'
            : 'Timer started on "${widget.task.name}". $note',
      );
    }
  }

  /// Pauses the running timer and opens the timesheet entry sheet to save it.
  /// On a successful save the timesheet list is refreshed and [TaskInfoCard.onTimerSaved] is called.
  Future<void> _onStop(TimesheetProvider timerProv) async {
    final timesheetId = timerProv.activeTimesheetId!;
    final elapsed = timerProv.activeElapsed;
    final projectItem =
        timerProv.activeTask ??
        ProjectItem(
          id: widget.task.id,
          name: widget.task.name,
          projectName: widget.task.projectName,
          stageName: widget.task.stageName,
          isShift: _onShift,
        );

    timerProv.pauseGlobalTimer();

    if (!mounted) return;

    final saved = await TimesheetEntrySheet.show(
      context,
      task: projectItem,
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
      widget.onTimerSaved?.call();
    }
  }

  /// Asks for confirmation, then discards the running timer and cancels its timesheet on the server.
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

  // ── Odoo 20 visit workflow ─────────────────────────────────────────────
  //
  // START VISIT (photo required) -> sign in + timer. While working:
  // STOP TODAY'S WORK (photo, timer saved as a timesheet on the visit) or
  // FINISH TASK (photo, timer saved, visit completed).

  /// Progress message of the current visit-workflow step; non-null shows a spinner instead of the buttons.
  String? _busyLabel;

  /// Opens the camera and returns the captured image bytes, or null if cancelled or unavailable.
  /// Shows an explanatory snackbar in both of those cases.
  Future<Uint8List?> _capturePhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (picked == null) {
        if (mounted) {
          CustomSnackbar.showInfo(context, 'A photo is required to continue.');
        }
        return null;
      }
      return await File(picked.path).readAsBytes();
    } catch (_) {
      if (mounted) {
        CustomSnackbar.showError(
          context,
          'Could not open the camera. Please allow camera access and try again.',
        );
      }
      return null;
    }
  }

  /// Takes + uploads a photo. Returns false (with a message shown) if either
  /// step fails, so the caller doesn't go on to change anything.
  Future<bool> _photoStep(String title) async {
    final bytes = await _capturePhoto();
    if (bytes == null || !mounted) return false;
    return _uploadPhoto(bytes, title);
  }

  /// Uploads [bytes] as an attachment named [title] on this visit.
  /// Returns false (after showing an error and clearing the busy label) if the upload fails.
  Future<bool> _uploadPhoto(Uint8List bytes, String title) async {
    setState(() => _busyLabel = 'Uploading photo...');
    final err = await PlanningFsmService.uploadSlotPhoto(
      slotId: widget.task.id,
      bytes: bytes,
      title: title,
    );
    if (!mounted) return false;
    if (err != null) {
      setState(() => _busyLabel = null);
      CustomSnackbar.showError(context, 'Photo upload failed: $err');
      return false;
    }
    return true;
  }

  /// Runs the Start Visit / Start Work flow: photo, timer-switch check, photo upload,
  /// then (when [signIn]) marks the visit started and finally starts the timer if the
  /// server supports timesheets. Notifies [TaskInfoCard.onVisitStarted] when done.
  Future<void> _startWork(TimesheetProvider tp, {required bool signIn}) async {
    if (_busyLabel != null) return;
    setState(() => _busyLabel = 'Opening camera...');
    try {
      // Photo first. If another task's timer is running, ask what to do with
      // it only after the photo is taken, and upload nothing until the user
      // has confirmed (so cancelling leaves no stray photo on this visit).
      final bytes = await _capturePhoto();
      if (bytes == null || !mounted) return;

      if (widget.task.displayTimesheetTimer) {
        setState(() => _busyLabel = 'Checking running timer...');
        if (!await TimerSwitch.resolve(
          context,
          tp,
          newTaskId: widget.task.id,
      newIsShift: _onShift,
        )) {
          return;
        }
        if (!mounted) return;
      }

      if (!await _uploadPhoto(
        bytes,
        signIn ? 'Start visit photo' : 'Start work photo',
      )) {
        return;
      }
      if (signIn) {
        setState(() => _busyLabel = 'Starting visit...');
        final err = await TaskService().startTask(widget.task.id);
        if (!mounted) return;
        if (err != null) {
          CustomSnackbar.showError(context, err);
          return;
        }
      }

      if (widget.task.displayTimesheetTimer) {
        setState(() => _busyLabel = 'Starting timer...');
        final timesheetId = await _startTimerHere();
        if (!mounted) return;
        if (timesheetId == null) {
          final msg =
              TimesheetService.lastError ?? 'Could not start the timer.';
          CustomSnackbar.showInfo(context, 'Visit started, but $msg');
        } else {
          tp.startGlobalTimer(
            ProjectItem(
              id: widget.task.id,
              name: widget.task.name,
              projectName: widget.task.projectName,
              stageName: widget.task.stageName,
              isShift: _onShift,
            ),
            timesheetId,
          );
          CustomSnackbar.showSuccess(context, 'Visit started');
        }
      } else if (mounted) {
        CustomSnackbar.showSuccess(context, 'Visit started');
      }
      widget.onVisitStarted?.call();
    } finally {
      if (mounted) setState(() => _busyLabel = null);
    }
  }

  /// The timer can't be turned into a timesheet (Timesheets were removed
  /// from the server, or the save failed): says why and lets the user discard
  /// the recorded time -- otherwise a timer like that could never be stopped.
  /// Returns true if the timer was discarded (the caller may carry on) and
  /// false if the user chose to keep it running.
  Future<bool> _offerDiscard(TimesheetProvider tp, String reason) async {
    final elapsed = tp.activeElapsed;
    final confirmed = await ConfirmDiscardDialog.show(
      context,
      title: "Timer can't be saved",
      message:
          '$reason\n\nDiscard the recorded time (${_fmt(elapsed)}) and continue?',
      cancelLabel: 'Keep timer',
      discardLabel: 'Discard time',
    );
    if (confirmed != true) return false;
    final taskId = tp.activeTaskId;
    final timesheetId = tp.activeTimesheetId;
    tp.clearGlobalTimer();
    if (taskId != null && timesheetId != null) {
      // Best effort: removes the empty timesheet line the timer created.
      await tp.cancelTimer(timesheetId: timesheetId, taskId: taskId);
    }
    return true;
  }

  /// Stops the running timer and saves it as a timesheet on the visit.
  /// Time under a minute is saved as one minute. If saving is impossible or
  /// fails, the user is offered to discard the time instead. Returns true
  /// when the timer was saved or discarded, false if it is left running.
  Future<bool> _saveRunningTimer(TimesheetProvider tp) async {
    final timesheetId = tp.activeTimesheetId;
    if (timesheetId == null) return true;
    final taskId = widget.task.id;

    // Timesheets are gone from this visit: nothing to save the time to.
    if (!widget.task.displayTimesheetTimer) {
      setState(() => _busyLabel = null);
      return _offerDiscard(
        tp,
        'Timesheets are no longer available on this server, so the recorded '
        'time can\'t be saved.',
      );
    }

    // Under a minute is saved as one minute.
    final elapsed = minimumTimesheet(tp.activeElapsed);

    setState(() => _busyLabel = 'Saving timesheet...');
    final ok = await tp.stopTimer(
      taskId: taskId,
      timesheetId: timesheetId,
      elapsed: elapsed,
      description: 'Field Service: ${_today()}',
    );
    // Hours are saved on the server by now: always drop the app timer, even
    // if this card was closed meanwhile, or the same time could be saved twice.
    if (ok) tp.clearGlobalTimer();
    if (!mounted) return ok;
    if (!ok) {
      setState(() => _busyLabel = null);
      return _offerDiscard(
        tp,
        tp.error ?? 'The timesheet could not be saved. Please try again.',
      );
    }
    context.read<TimesheetListProvider>().refresh();
    widget.onTimerSaved?.call();
    CustomSnackbar.showSuccess(context, 'Timesheet added to the visit');
    return true;
  }

  /// Runs the Stop Work / Finish Task flow: takes a photo, saves the running timer (if any
  /// is running on this visit) and, when [finish] is true, completes the visit through
  /// [TaskInfoCard.onCompleteVisit].
  Future<void> _stopWork(TimesheetProvider tp, {required bool finish}) async {
    if (_busyLabel != null) return;
    // Saving the timer refreshes the page, which can rebuild this card; keep
    // the parent's callback so "Finish Task" still completes the visit.
    final complete = widget.onCompleteVisit;
    setState(() => _busyLabel = 'Opening camera...');
    try {
      if (!await _photoStep(finish ? 'Finish task photo' : 'Stop work photo')) {
        return;
      }
      final running = tp.isRunningOn(widget.task.id, shift: _onShift);
      if (running && !await _saveRunningTimer(tp)) return;
      if (mounted) setState(() => _busyLabel = null);
      if (finish) complete?.call();
    } finally {
      if (mounted) setState(() => _busyLabel = null);
    }
  }

  /// Solid (filled) or outlined action button. The label shrinks / wraps to
  /// fit, so it also works when two share a row on a narrow screen.
  Widget _visitButton(
    String label,
    List<List<dynamic>> icon,
    VoidCallback? onTap, {
    bool filled = true,
  }) {
    final fg = filled ? Colors.white : primaryColor;
    return Material(
      color: Colors.transparent,
      child: Ink(
        decoration: BoxDecoration(
          color: filled ? primaryColor : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: filled ? null : Border.all(color: primaryColor, width: 1.5),
          boxShadow: filled
              ? [
                  BoxShadow(
                    color: primaryColor.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  HugeIcon(icon: icon, color: fg, size: 20),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Two actions side by side. On a very narrow width they stack instead
  /// of being squeezed.
  Widget _buttonPair(Widget first, Widget second) {
    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth < 240) {
          return Column(children: [first, const SizedBox(height: 10), second]);
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: first),
              const SizedBox(width: 10),
              Expanded(child: second),
            ],
          ),
        );
      },
    );
  }

  /// e.g. "Oct 16, 2026" -- the day the stop button was tapped.
  String _today() {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final d = DateTime.now();
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  /// Formats [d] as `HH:MM:SS`.
  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
  }

  /// Builds a blue informational box with a [title] and [message], used when the visit cannot be started.
  Widget _infoNote(bool isDark, String title, String message) {
    final fg = isDark ? Colors.white : Colors.black87;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.statusBlue.withValues(alpha: isDark ? 0.12 : 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.statusBlue.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const HugeIcon(
            icon: HugeIcons.strokeRoundedInformationCircle,
            color: AppColors.statusBlue,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  message,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Null when the visit is already completed (nothing left to do).
  Widget? _buildPlanningSection(bool isDark, TimesheetProvider tp) {
    final stage = widget.task.stageId;
    if (stage != 1 && stage != 2 && stage != 3) return null;

    if (_busyLabel != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: MoboLoader(),
            ),
            const SizedBox(width: 12),
            Text(_busyLabel!),
          ],
        ),
      );
    }

    final running = tp.isRunningOn(widget.task.id, shift: _onShift);
    final canTime = widget.task.displayTimesheetTimer;

    // Same rule as Odoo's own Start button: only a published (scheduled)
    // visit that has a customer can be started.
    if (stage == 1) {
      return _infoNote(
        isDark,
        'Draft visit',
        'This visit is not published yet. It can be started once it is '
            'scheduled in Odoo.',
      );
    }
    if (stage != 3 && widget.task.partnerId == null) {
      return _infoNote(
        isDark,
        'No customer',
        'Add a customer to this visit (Edit) before starting it.',
      );
    }

    if (stage != 3) {
      return _visitButton(
        'Start Visit',
        HugeIcons.strokeRoundedPlay,
        () => _startWork(tp, signIn: true),
      );
    }

    if (running) {
      return Column(
        children: [
          Text(
            _fmt(tp.activeElapsed),
            style: TextStyle(
              fontSize: 34,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 14),
          // Timesheets were removed from the server while this timer ran:
          // explain why it can't be saved and make discarding it obvious.
          if (!canTime) ...[
            _infoNote(
              isDark,
              'Timesheets unavailable',
              'This server no longer has Timesheets, so the recorded time '
                  "can't be saved. Discard the timer, or finish the task.",
            ),
            const SizedBox(height: 12),
          ],
          _buttonPair(
            canTime
                ? _visitButton(
                    'Stop Work',
                    HugeIcons.strokeRoundedStop,
                    () => _stopWork(tp, finish: false),
                  )
                : _visitButton(
                    'Discard Timer',
                    HugeIcons.strokeRoundedDelete02,
                    () => _onDiscard(tp),
                  ),
            _visitButton(
              'Finish Task',
              HugeIcons.strokeRoundedCheckmarkCircle02,
              () => _stopWork(tp, finish: true),
              filled: false,
            ),
          ),
          if (canTime)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                onPressed: () => _onDiscard(tp),
                child: Text(
                  'Discard timer',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                ),
              ),
            ),
        ],
      );
    }

    if (!canTime) {
      return _visitButton(
        'Finish Task',
        HugeIcons.strokeRoundedCheckmarkCircle02,
        () => _stopWork(tp, finish: true),
      );
    }

    return _buttonPair(
      _visitButton(
        'Start Work',
        HugeIcons.strokeRoundedPlay,
        () => _startWork(tp, signIn: false),
      ),
      _visitButton(
        'Finish Task',
        HugeIcons.strokeRoundedCheckmarkCircle02,
        () => _stopWork(tp, finish: true),
        filled: false,
      ),
    );
  }

  /// Builds the Odoo 17-19 timer area: a Start Timer button when no timer runs on this task,
  /// otherwise a [TimerContainer] with pause/resume, discard and save controls.
  Widget _buildTimerSection(bool isDark, TimesheetProvider timerProv) {
    final isThisTaskTimerRunning =
        timerProv.isRunningOn(widget.task.id, shift: _onShift);

    if (!isThisTaskTimerRunning) {
      return Material(
        color: Colors.transparent,
        child: Ink(
          decoration: BoxDecoration(
            color: primaryColor,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: primaryColor.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: InkWell(
            onTap: _isStarting ? null : () => _onStart(timerProv),
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: _isStarting
                        ? const SizedBox(
                            key: ValueKey('spinner'),
                            width: 18,
                            height: 18,
                            child: MoboLoader(color: Colors.white),
                          )
                        : const HugeIcon(
                            key: ValueKey('play'),
                            icon: HugeIcons.strokeRoundedPlayCircle,
                            color: Colors.white,
                            size: 22,
                          ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, anim) =>
                        FadeTransition(opacity: anim, child: child),
                    child: Text(
                      _isStarting ? 'Starting...' : 'Start Timer',
                      key: ValueKey(_isStarting),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return TimerContainer(
      projectName: timerProv.activeTask?.projectName ?? widget.task.projectName,
      taskName: timerProv.activeTask?.name ?? widget.task.name,
      elapsed: timerProv.activeElapsed,
      isRunning: !timerProv.isTimerPaused,
      isPaused: timerProv.isTimerPaused,
      onTogglePlayPause: () {
        if (timerProv.isTimerPaused) {
          timerProv.resumeGlobalTimer();
        } else {
          timerProv.pauseGlobalTimer();
        }
      },
      onDiscard: () => _onDiscard(timerProv),
      onSave: () => _onStop(timerProv),
      isDark: isDark,
      showBorder: false,
    );
  }

  /// Which visual "shape" the action area is currently in. Used purely as
  /// an [AnimatedSwitcher] key: while a mode stays the same (e.g. the timer
  /// keeps running and only its digits tick upward), the section rebuilds
  /// normally without re-triggering the enter/exit transition; it only
  /// animates when the mode itself actually changes.
  String _sectionMode(TaskModel task, TimesheetProvider tp) {
    final runningHere = tp.isRunningOn(task.id, shift: _onShift);
    if (!FsmGateway.isPlanningCached) {
      return runningHere ? 'timer_running' : 'timer_idle';
    }
    if (_busyLabel != null) return 'busy';
    if (task.stageId != 3) return 'start_visit';
    if (runningHere) {
      return task.displayTimesheetTimer ? 'running' : 'running_no_timesheets';
    }
    return task.displayTimesheetTimer ? 'start_work_pair' : 'finish_only';
  }

  /// Crossfades + scales between action-section modes, and animates the
  /// surrounding height change along with it, so e.g. "Start Visit" (one
  /// button) swapping for the running timer (digits + two buttons) grows
  /// smoothly instead of snapping to the new size.
  Widget _animatedSection(TaskModel task, TimesheetProvider tp, Widget child) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.97, end: 1.0).animate(anim),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_sectionMode(task, tp)),
          child: child,
        ),
      ),
    );
  }

  /// Round outlined icon button used for the customer's Call / Navigate.
  Widget _contactButton({
    required List<List<dynamic>> icon,
    required String tooltip,
    required bool isDark,
    required VoidCallback onTap,
    required Color color,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: color.withValues(alpha: isDark ? 0.18 : 0.10),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(
              child: HugeIcon(icon: icon, color: color, size: 20),
            ),
          ),
        ),
      ),
    );
  }

  /// Builds the bottom action area (visit workflow on Odoo 20, timer
  /// otherwise), animated between modes. Collapses to nothing when there is no
  /// action; [leadingDivider] adds a divider above it.
  ///
  /// Scoped to its own `Consumer` (not a blanket `context.watch` at the top
  /// of `build`) so the timer's once-a-second tick only rebuilds this
  /// bottom action area — not the whole card's title/address/schedule text
  /// above it, none of which ever changes from a tick. That used to mean a
  /// full-card rebuild every second while any timer ran.
  Widget _buildActionSection(
    bool isDark,
    TaskModel task, {
    bool leadingDivider = true,
  }) {
    return Consumer<TimesheetProvider>(
      builder: (context, timerProv, _) {
        final section = FsmGateway.isPlanningCached
            ? _buildPlanningSection(isDark, timerProv)
            : (task.displayTimesheetTimer
                  ? _buildTimerSection(isDark, timerProv)
                  : null);
        if (section == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (leadingDivider) ...[
              const SizedBox(height: 16),
              Divider(color: isDark ? Colors.grey[800] : Colors.grey[200]),
              const SizedBox(height: 12),
            ],
            _animatedSection(task, timerProv, section),
          ],
        );
      },
    );
  }

  @override
  /// Builds the card; with [TaskInfoCard.actionsOnly] only the action area is returned.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final stageColor = widget.stageColor;
    final task = widget.task;

    if (widget.actionsOnly) {
      return _buildActionSection(isDark, task, leadingDivider: false);
    }

    final cardBg = isDark ? AppColors.cardDark : Colors.white;
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.07),
      blurRadius: 14,
      offset: const Offset(0, 4),
    );

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [shadow],
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  task.name,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    color: primaryColor,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              if (task.statusLabel.isNotEmpty)
                Container(
                  decoration: BoxDecoration(
                    color: stageColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    task.statusLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: stageColor,
                    ),
                  ),
                ),
            ],
          ),
          if (task.assigneeName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              task.assigneeName,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ],
          const SizedBox(height: 6),
          if (task.projectName.isNotEmpty)
            Text(
              task.projectName,
              style: TextStyle(
                color: isDark ? Colors.white54 : Colors.grey.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (task.partnerName.isNotEmpty ||
              task.partnerAddress.isNotEmpty ||
              ContactLauncher.cleanPhone(task.partnerPhone).isNotEmpty) ...[
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (task.partnerName.isNotEmpty)
                        Text(
                          task.partnerName,
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white60 : Colors.black87,
                          ),
                        ),
                      if (task.partnerAddress.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          task.partnerAddress,
                          style: TextStyle(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white54 : Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (ContactLauncher.cleanPhone(task.partnerPhone).isNotEmpty) ...[
                  const SizedBox(width: 10),
                  _contactButton(
                    icon: HugeIcons.strokeRoundedCall02,
                    tooltip: 'Call customer',
                    isDark: isDark,
                    color: AppColors.statusBlue,
                    onTap: () =>
                        ContactLauncher.dial(context, task.partnerPhone),
                  ),
                ],
                if (task.partnerAddress.trim().isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _contactButton(
                    icon: HugeIcons.strokeRoundedLocation01,
                    tooltip: 'Navigate with Google Maps',
                    isDark: isDark,
                    color: AppColors.statusRed,
                    onTap: () =>
                        ContactLauncher.navigate(context, task.partnerAddress),
                  ),
                ],
              ],
            ),
          ],
          if (task.scheduledStart.isNotEmpty ||
              task.scheduledEnd.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              [
                if (task.scheduledStart.isNotEmpty) task.scheduledStart,
                if (task.scheduledEnd.isNotEmpty) task.scheduledEnd,
              ].join(' → '),
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white54 : Colors.blue,
              ),
            ),
          ],
          _buildActionSection(isDark, task),
        ],
      ),
    );
  }
}
