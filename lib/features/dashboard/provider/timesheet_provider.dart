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

class TimesheetProvider extends ChangeNotifier with WidgetsBindingObserver {
  final TimesheetService _service;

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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _handleAppResume();
  }

  ///  Task list

  List<ProjectItem> _tasks = [];
  bool _isLoading = false;
  String? _error;
  String _query = '';

  List<ProjectItem> get tasks => _tasks;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String get query => _query;

  ///  Filtered Task list

  List<ProjectItem> get filtered {
    if (_query.isEmpty) return _tasks;
    final q = _query.toLowerCase();
    return _tasks
        .where(
          (t) =>
              t.name.toLowerCase().contains(q) ||
              t.projectName.toLowerCase().contains(q),
        )
        .toList();
  }

  void setQuery(String v) {
    _query = v;
    notifyListeners();
  }

  Future<void> fetchTasks() async {
    if (_isLoading) return;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _tasks = await _service.fetchProjects();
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
  int? _activeTimesheetId;
  ProjectItem? _activeTask;
  Stopwatch? _stopwatch;
  Duration _accumulatedDuration = Duration.zero;
  DateTime? _timerStartTime;
  DateTime? _lastResumeTime;
  bool _isTimerPaused = false;
  Timer? _ticker;

  int? get activeTaskId => _activeTaskId;
  int? get activeTimesheetId => _activeTimesheetId;
  Duration get activeElapsed =>
      _accumulatedDuration + (_stopwatch?.elapsed ?? Duration.zero);

  /// True whenever a timer session exists — running OR paused. (Whether it's
  /// actively ticking right now is [isTimerPaused].)
  bool get isTimerRunning => _stopwatch != null;
  bool get isTimerPaused => _isTimerPaused;
  ProjectItem? get activeTask => _activeTask;

  /// ── Global Active Timer State

  static const String _timerStateKey = 'active_timer_state';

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

  ///Timer operations
  //
  // The invariant these three methods maintain: [_accumulatedDuration]
  // holds every COMPLETED segment, and the stopwatch only ever measures the
  // segment running right now, counting up from zero. [activeElapsed] is
  // the sum of the two, so the stopwatch must be reset the moment its time
  // is folded into the accumulated total — otherwise that segment is
  // counted twice.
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

  ///Timer operations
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
    } catch (e) {
      if (kDebugMode) print('TimesheetProvider: auto-stop save failed: $e');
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
    } catch (e) {
      if (kDebugMode)
        print('TimesheetProvider: failed to persist timer state: $e');
    }
  }

  Future<void> _clearPersistedTimerState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_timerStateKey);
    } catch (e) {
      if (kDebugMode)
        print('TimesheetProvider: failed to clear persisted timer state: $e');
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
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;

      final taskId = data['taskId'] as int?;
      final timesheetId = data['timesheetId'] as int?;
      final startTimeStr = data['startTime'] as String?;
      if (taskId == null || timesheetId == null || startTimeStr == null) return;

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
    } catch (e) {
      if (kDebugMode)
        print('TimesheetProvider: failed to restore timer state: $e');
      await _clearPersistedTimerState();
    }
  }

  bool _isSubmitting = false;
  bool get isSubmitting => _isSubmitting;

  /// Returns the created timesheet (analytic line) id, or null on failure.
  Future<int?> startTimer(int taskId) => _service.startTimer(taskId);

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

  Future<void> cancelTimer({required int timesheetId, required int taskId}) =>
      _service.cancelTimer(timesheetId: timesheetId, taskId: taskId);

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
