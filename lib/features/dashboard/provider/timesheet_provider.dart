import '../../../core/const/timer_rules.dart';
import '../../../core/services/timer_notification_service.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../model/project_item_model.dart';
import '../services/timesheet_service.dart';

/// Keeps the ongoing "timer running" notification in step with the timer.
extension _TimerNotificationSync on TimesheetProvider {
  /// Shows the notification for the active timer (live while running, frozen while paused), or removes it when no timer exists.
  void _syncNotification() {
    final id = _activeTaskId;
    if (_stopwatch == null || id == null) {
      TimerNotificationService.instance.cancel();
      return;
    }
    TimerNotificationService.instance.show(
      taskId: id,
      title: _activeTask?.name ?? '',
      project: _activeTask?.projectName ?? '',
      elapsed: activeElapsed,
      paused: _isTimerPaused,
    );
  }
}

/// Owns the app-wide work timer and the task list used to pick what to time.
///
/// Elapsed time is measured with a stopwatch plus an accumulated duration, and the
/// session is persisted so it survives the app being killed. A notification mirrors
/// the timer, and the timer is resynced when the app returns to the foreground.
class TimesheetProvider extends ChangeNotifier with WidgetsBindingObserver {
  /// Service that reads tasks and records timesheet entries on Odoo.
  final TimesheetService _service;

  /// Creates the provider, starts observing app lifecycle changes and restores any timer that was running when the app last closed.
  TimesheetProvider({TimesheetService? service})
    : _service = service ?? TimesheetService() {
    WidgetsBinding.instance.addObserver(this);
    _restoreTimerState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    super.dispose();
  }

  /// Resyncs the running timer when the app returns to the foreground.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _handleAppResume();
  }

  //  Task list

  /// Tasks and shifts offered by the task picker.
  List<ProjectItem> _tasks = [];
  /// Whether the task list is being fetched.
  bool _isLoading = false;
  /// Message of the last failed fetch or timer save, or null.
  String? _error;
  /// Current search text of the task picker.
  String _query = '';

  /// Tasks and shifts offered by the task picker.
  List<ProjectItem> get tasks => _tasks;
  /// Whether the task list is being fetched.
  bool get isLoading => _isLoading;
  /// Message of the last failed fetch or timer save, or null.
  String? get error => _error;
  /// Current search text of the task picker.
  String get query => _query;

  //  Filtered Task list

  /// The tasks that match [query] in their name, project or shift name; all tasks when the query is empty.
  List<ProjectItem> get filtered {
    if (_query.isEmpty) return _tasks;
    final q = _query.toLowerCase();
    return _tasks.where((t) => t.matches(q)).toList();
  }

  /// The task picker's search (see ProjectPickerSheet, which starts every
  /// opening with it empty).
  void setQuery(String v) {
    if (v == _query) return;
    _query = v;
    notifyListeners();
  }

  /// Loads the tasks the user can time.
  ///
  /// On failure the previous list is kept and [error] is set, so a failed request is
  /// not mistaken for "no tasks assigned".
  Future<void> fetchTasks() async {
    if (_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final result = await _service.fetchProjects();
      // fetchProjects never throws: a failed read comes back as [] with the
      // reason in TimesheetService.lastError. Without this check a dropped
      // request was indistinguishable from "no tasks assigned to you" -- the
      // picker said there were no tasks when the server simply hadn't
      // answered. Keep whatever list we already had rather than blanking it.
      final failure = TimesheetService.lastError;
      if (result.isEmpty && failure != null) {
        _error = failure;
      } else {
        _tasks = result;
      }
    } catch (e) {
      _error = e.toString();
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// ── Global Active Timer State ───────────────────────────────────────────
  /// Elapsed time is computed from a [Stopwatch] plus an accumulated-so-far
  /// [Duration] — not a plain incrementing counter — so it stays accurate
  /// even if the OS throttles the periodic tick while the app is
  /// backgrounded. [_handleAppResume] resyncs it the moment the app comes
  /// back to the foreground, and the whole session is persisted to disk on
  /// every change so it survives the app being fully killed and relaunched
  /// (see [_persistTimerState]/[_restoreTimerState]).
  int? _activeTaskId;
  /// Id of the open timesheet line the timer is recording into.
  int? _activeTimesheetId;
  /// The task or shift being timed.
  ProjectItem? _activeTask;
  /// Measures the segment currently running; null when there is no timer session.
  Stopwatch? _stopwatch;
  /// Total of the completed segments of the session (reset to zero on start).
  Duration _accumulatedDuration = Duration.zero;
  /// When the timer session started.
  DateTime? _timerStartTime;
  /// When the current segment started, used to rebuild elapsed time after a restart.
  DateTime? _lastResumeTime;
  /// Whether the timer session is paused.
  bool _isTimerPaused = false;
  /// One-second ticker that notifies listeners while the timer is running.
  Timer? _ticker;

  /// Id of the task or shift being timed, or null.
  int? get activeTaskId => _activeTaskId;
  /// Id of the timesheet line the timer is recording into, or null.
  int? get activeTimesheetId => _activeTimesheetId;
  /// Total time recorded in the current session, across pauses.
  Duration get activeElapsed =>
      _accumulatedDuration + (_stopwatch?.elapsed ?? Duration.zero);

  /// True whenever a timer session exists — running OR paused. (Whether it's
  /// actively ticking right now is [isTimerPaused].)
  bool get isTimerRunning => _stopwatch != null;
  /// Whether the timer session is paused.
  bool get isTimerPaused => _isTimerPaused;
  /// The task or shift being timed, or null.
  ProjectItem? get activeTask => _activeTask;

  /// Whether the running timer is on this task ([shift]: this Odoo 20
  /// shift). A task and a shift can have the same id number.
  bool isRunningOn(int id, {bool shift = false}) =>
      isTimerRunning &&
      _activeTaskId == id &&
      (_activeTask?.isShift ?? false) == shift;

  // ── Global Active Timer State

  /// Shared-preferences key under which the timer session is persisted.
  static const String _timerStateKey = 'active_timer_state';

  /// Starts a new timer session for [task] recording into [timesheetId], then persists it and shows the notification.
  void startGlobalTimer(ProjectItem task, int timesheetId) {
    _ticker?.cancel();
    _activeTaskId = task.id;
    _activeTimesheetId = timesheetId;
    _activeTask = task;
    _accumulatedDuration = Duration.zero;
    _stopwatch = Stopwatch()..start();
    _isTimerPaused = false;
    _timerStartTime = DateTime.now();
    _lastResumeTime = _timerStartTime;

    _startTicker();
    _persistTimerState();
    notifyListeners();
    _syncNotification();
  }

  /// Starts the one-second ticker that refreshes listeners while the timer runs.
  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_stopwatch == null) {
        timer.cancel();
        return;
      }
      notifyListeners();
    });
  }

  //Timer operations
  //
  // The invariant these three methods maintain: [_accumulatedDuration]
  // holds every COMPLETED segment, and the stopwatch only ever measures the
  // segment running right now, counting up from zero. [activeElapsed] is
  // the sum of the two, so the stopwatch must be reset the moment its time
  // is folded into the accumulated total — otherwise that segment is
  // counted twice.
  /// Pauses the timer, folding the running segment into the accumulated time.
  ///
  /// Also pauses the server-side timer without waiting for the result.
  void pauseGlobalTimer() {
    if (_stopwatch == null || !_stopwatch!.isRunning) return;
    _stopwatch!.stop();
    _ticker?.cancel();
    _isTimerPaused = true;
    // stop() freezes the stopwatch but KEEPS its elapsed value, so the old
    // `_accumulatedDuration = activeElapsed` (accumulated + elapsed) left
    // that elapsed time sitting in both places at once — the displayed
    // total jumped by the length of the segment the instant you hit pause,
    // and resume then folded it in a second time, so every pause/resume
    // cycle permanently added the segment twice.
    _accumulatedDuration += _stopwatch!.elapsed;
    _stopwatch!.reset();
    _persistTimerState();
    notifyListeners();
    _syncNotification();
    // Fire-and-forget: keep Odoo's own timer.timer record paused too, so it
    // stops counting there instead of silently continuing in the background
    // while the app shows the timer paused.
    if (_activeTimesheetId != null) {
      _service.pauseTimer(_activeTimesheetId!);
    }
  }

  /// Resumes a paused timer with a fresh stopwatch segment, and resumes the server-side timer.
  void resumeGlobalTimer() {
    if (_stopwatch == null || _stopwatch!.isRunning) return;
    // Everything up to the pause already sits in _accumulatedDuration and
    // the stopwatch was zeroed there, so this fold is normally a no-op —
    // it's kept so that a stopwatch left holding unfolded time by any other
    // path is absorbed rather than silently discarded.
    _accumulatedDuration += _stopwatch!.elapsed;
    _stopwatch!
      ..reset()
      ..start();
    _isTimerPaused = false;
    _lastResumeTime = DateTime.now();
    _startTicker();
    _persistTimerState();
    notifyListeners();
    _syncNotification();
    if (_activeTimesheetId != null) {
      _service.resumeTimer(_activeTimesheetId!);
    }
  }

  /// Discards the timer session in memory and on disk and removes the notification, without saving anything to Odoo.
  void clearGlobalTimer() {
    _ticker?.cancel();
    _ticker = null;
    _activeTaskId = null;
    _activeTimesheetId = null;
    _accumulatedDuration = Duration.zero;
    _stopwatch = null;
    _isTimerPaused = false;
    _activeTask = null;
    _timerStartTime = null;
    _lastResumeTime = null;
    _clearPersistedTimerState();
    notifyListeners();
    _syncNotification();
  }

  //Timer operations
  /// Stops the running timer and saves its time (at least one minute) as a completed entry.
  ///
  /// The local timer is cleared first; a failed save is ignored so the entry can be
  /// added manually. Does nothing when no timer is active.
  Future<void> autoStopAndSaveRunningTimer() async {
    if (_activeTaskId == null || _activeTimesheetId == null) return;

    final taskId = _activeTaskId!;
    final timesheetId = _activeTimesheetId!;
    final elapsed = minimumTimesheet(activeElapsed);
    final taskName = _activeTask?.name ?? 'Task';

    clearGlobalTimer();

    try {
      await _service.stopTimer(
        taskId: taskId,
        timesheetId: timesheetId,
        elapsed: elapsed,
        description: 'Completed: $taskName',
      );
    } catch (_) {
      // Best-effort: the entry can still be added manually.
    }
  }

  /// Called when the app returns to the foreground. If a timer is actively
  /// running (not paused), fold whatever time passed while backgrounded into
  /// the accumulated duration and restart the ticker — the periodic timer
  /// itself may have been suspended by the OS while backgrounded, so it's
  /// restarted fresh rather than trusted to have kept ticking.
  void _handleAppResume() {
    if (_stopwatch == null || _isTimerPaused) return;
    // Same fold-then-reset shape as pause/resume above. This one was always
    // correct (it replaced the stopwatch with a fresh zeroed one), but it's
    // written the same way here so all three sites share one obvious
    // invariant rather than three near-identical blocks where only some
    // were right.
    _accumulatedDuration += _stopwatch!.elapsed;
    _stopwatch!
      ..reset()
      ..start();
    _lastResumeTime = DateTime.now();
    _startTicker();
    _persistTimerState();
    notifyListeners();
    _syncNotification();
  }

  /// Saves the timer session to shared preferences so it survives an app restart. Failures are ignored.
  ///
  /// The snapshot is taken before the first await and dropped if the timer is
  /// cleared meanwhile, so a stopped timer is never resurrected.
  Future<void> _persistTimerState() async {
    final taskId = _activeTaskId;
    final startTime = _timerStartTime;
    if (taskId == null || startTime == null) return;

    // Snapshot everything BEFORE the first await. The guard above used to be
    // followed by `_timerStartTime!` read after `getInstance()` yielded, so a
    // clearGlobalTimer() landing in that gap either threw on the null check
    // or — worse — wrote a snapshot of a timer that no longer existed,
    // resurrecting it on the next launch.
    final data = <String, dynamic>{
      'taskId': taskId,
      'timesheetId': _activeTimesheetId,
      'taskName': _activeTask?.name,
      'projectName': _activeTask?.projectName,
      'stageName': _activeTask?.stageName,
      'isShift': _activeTask?.isShift ?? false,
      'startTime': startTime.toIso8601String(),
      'lastResumeTime': _lastResumeTime?.toIso8601String(),
      'isPaused': _isTimerPaused,
      'accumulatedSeconds': _accumulatedDuration.inSeconds,
    };

    try {
      final prefs = await SharedPreferences.getInstance();
      // The timer may have been stopped while we were waiting; don't write a
      // snapshot that _clearPersistedTimerState has already superseded.
      if (_activeTaskId == null || _timerStartTime == null) return;
      await prefs.setString(_timerStateKey, jsonEncode(data));
    } catch (_) {
      // Persisting is best-effort; the timer keeps running in memory.
    }
  }

  /// Removes the persisted timer session. Failures are ignored.
  Future<void> _clearPersistedTimerState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_timerStateKey);
    } catch (_) {
      // A stale snapshot is harmless; the next save overwrites it.
    }
  }

  /// Restores an in-progress timer session from disk on provider startup —
  /// e.g. after the app was fully killed while a timer was running. Total
  /// elapsed = accumulatedSeconds + (now − lastResumeTime), the same formula
  /// [_handleAppResume] uses, so the timer picks up exactly where it would
  /// have been had the app never closed.
  Future<void> _restoreTimerState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_timerStateKey);
      if (raw == null) {
        // No timer to resume: clear a "timer running" notification that an
        // earlier run of the app may have left behind.
        TimerNotificationService.instance.cancel();
        return;
      }
      final data = jsonDecode(raw) as Map<String, dynamic>;

      final taskId = data['taskId'] as int?;
      final timesheetId = data['timesheetId'] as int?;
      final startTimeStr = data['startTime'] as String?;
      if (taskId == null || timesheetId == null || startTimeStr == null) {
        TimerNotificationService.instance.cancel();
        await _clearPersistedTimerState();
        return;
      }

      final startTime = DateTime.parse(startTimeStr);
      final isPaused = data['isPaused'] == true;
      final accumulatedSeconds =
          (data['accumulatedSeconds'] as num?)?.toInt() ?? 0;

      int totalSeconds = accumulatedSeconds;
      final lastResumeStr = data['lastResumeTime'] as String?;
      if (!isPaused && lastResumeStr != null) {
        final lastResume = DateTime.tryParse(lastResumeStr);
        if (lastResume != null) {
          final deadSeconds = DateTime.now().difference(lastResume).inSeconds;
          if (deadSeconds > 0) totalSeconds += deadSeconds;
        }
      }

      _activeTaskId = taskId;
      _activeTimesheetId = timesheetId;
      _activeTask = ProjectItem(
        id: taskId,
        name: data['taskName']?.toString() ?? '',
        projectName: data['projectName']?.toString() ?? '',
        stageName: data['stageName']?.toString() ?? '',
        isShift: data['isShift'] == true,
      );
      _timerStartTime = startTime;
      _isTimerPaused = isPaused;
      _accumulatedDuration = Duration(seconds: totalSeconds);
      _lastResumeTime = DateTime.now();

      if (isPaused) {
        _stopwatch = Stopwatch();
      } else {
        _stopwatch = Stopwatch()..start();
        _startTicker();
      }
      notifyListeners();
      _syncNotification();
    } catch (_) {
      await _clearPersistedTimerState();
    }
  }

  /// Whether a timer save is in progress.
  bool _isSubmitting = false;
  /// Whether a timer save is in progress.
  bool get isSubmitting => _isSubmitting;

  /// Returns the created timesheet (analytic line) id, or null on failure.
  Future<int?> startTimer(int taskId) => _service.startTimer(taskId);

  /// Saves the timer's [elapsed] time and [description] on the timesheet line [timesheetId] of [taskId].
  ///
  /// Time under a minute is saved as one minute. Returns whether the save succeeded;
  /// [error] is set otherwise.
  Future<bool> stopTimer({
    required int taskId,
    required int timesheetId,
    required Duration elapsed,
    required String description,
  }) async {
    // Anything under a minute is saved as one minute.
    elapsed = minimumTimesheet(elapsed);
    _isSubmitting = true;
    _error = null;
    notifyListeners();
    try {
      final ok = await _service.stopTimer(
        taskId: taskId,
        timesheetId: timesheetId,
        elapsed: elapsed,
        description: description,
      );
      if (!ok)
        _error = TimesheetService.lastError ?? 'Failed to save timesheet.';
      return ok;
    } catch (e) {
      _error = e.toString();
      return false;
    } finally {
      _isSubmitting = false;
      notifyListeners();
    }
  }

  /// Cancels the timer on [taskId], deleting the timesheet line [timesheetId] created for it.
  Future<void> cancelTimer({required int timesheetId, required int taskId}) =>
      _service.cancelTimer(timesheetId: timesheetId, taskId: taskId);

  /// Clears the timer, the notification, the task list and the search text, for example on logout or account switch.
  void reset() {
    _ticker?.cancel();
    _ticker = null;
    _activeTaskId = null;
    _activeTimesheetId = null;
    _stopwatch = null;
    _accumulatedDuration = Duration.zero;
    _isTimerPaused = false;
    _activeTask = null;
    _timerStartTime = null;
    _lastResumeTime = null;
    _clearPersistedTimerState();
    _syncNotification();
    _tasks = [];
    _query = '';
    _error = null;
    _isLoading = false;
    _isSubmitting = false;
    notifyListeners();
  }
}
