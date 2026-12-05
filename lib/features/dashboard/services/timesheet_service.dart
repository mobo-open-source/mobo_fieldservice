import 'package:intl/intl.dart';

import '../../../core/const/required_modules.dart';
import '../../../core/exceptions/odoo_error_mapper.dart';
import '../../../core/const/timer_rules.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/timesheet_line_writer.dart';
import '../../shifts/model/shift_model.dart';
import '../../shifts/services/shift_service.dart';
import '../model/project_item_model.dart';

/// Starts, stops, pauses, logs and cancels timesheet timers in Odoo.
///
/// On Odoo 17-19 timers run on field service tasks (backed by `timer.timer`);
/// on Odoo 20 they run on shifts and the timer lives only in the app. Failures
/// are reported through [lastError] instead of exceptions.
class TimesheetService {
  /// Set by the last failed call below; null after a successful one. Lets
  /// callers show the real Odoo rejection reason (e.g. missing employee
  /// record, access rights, no Field Service project configured) instead of
  /// a generic "please try again" that gives no way to diagnose a failure.
  static String? lastError;

  /// True when [lastError] describes an expected server configuration state
  /// (e.g. the Timesheet/Field Service project isn't set up yet) rather than
  /// a genuine failure — callers show this as an informational notice
  /// instead of an error.
  static bool lastErrorIsInfo = false;

  /// Appended to a successful save's confirmation when the entry couldn't
  /// be linked to the specific visit -- see
  /// [FsmGateway.hasAnalyticLineSlotLink] for why (the Field Service -
  /// Sale - Timesheet module isn't installed/no longer installed, so
  /// there's no field left to make that link with). Without this, the
  /// entry looks identical to a normal one in the app, but shows up in
  /// Odoo's own Timesheets app with no task breakdown at all -- worth
  /// surfacing right when it happens instead of only discovering it later
  /// in Odoo.
  static Future<String?> noTaskLinkNote() async {
    if (await FsmGateway.isPlanning() &&
        !await FsmGateway.hasAnalyticLineSlotLink()) {
      return 'Logged under the general Field Service project — this '
          'server can\'t link it to the specific visit. Ask your '
          'administrator to install the '
          '${RequiredModules.fieldServiceTimesheet.label} module.';
    }
    return null;
  }

  /// Lists the items the timer picker offers for the current user.
  ///
  /// On Odoo 20 these are the user's shifts, otherwise the user's field service
  /// tasks (see [timerTaskDomain]). Returns an empty list on failure and sets
  /// [lastError].
  Future<List<ProjectItem>> fetchProjects() async {
    lastError = null;
    lastErrorIsInfo = false;
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final userId = session.userId;

    try {
      // Odoo 20: my shifts, with a task or without -- Odoo times a shift
      // whether or not it has a task. The timer runs on the shift, and its
      // time is logged on the shift and, when it has one, its task.
      if (await FsmGateway.isPlanning()) {
        final page = await (shiftService ?? ShiftService()).fetchShifts(
          mine: true,
          limit: 200,
          // The picker keeps Odoo's own order (by start date).
          sortBy: ShiftService.order,
        );
        return page.shifts.map(timerChoice).toList();
      }

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [
          timerTaskDomain(
            userId: userId,
            hasTemplateAncestor:
                await OdooSessionManager.hasTaskTemplateAncestorField(),
          ),
        ],
        'kwargs': {
          'fields': ['id', 'name', 'project_id', 'stage_id'],
          'order': 'name asc',
          'limit': 200,
        },
      });
      if (result is! List) return [];
      return result
          .whereType<Map<String, dynamic>>()
          .map(ProjectItem.fromMap)
          .toList();
    } catch (e) {
      lastError = OdooErrorMapper.toUserMessage(e);
      return [];
    }
  }

  /// Odoo 17-19: the tasks the timer (Start Timer, Log Hours) lists -- the
  /// user's Field Service tasks, leaving out templates and the subtasks
  /// Odoo doesn't show in their project.
  static List<dynamic> timerTaskDomain({
    required int userId,
    bool hasTemplateAncestor = false,
  }) => [
    ['is_fsm', '=', true],
    [
      'user_ids',
      'in',
      [userId],
    ],
    ['project_id', '!=', false],
    if (hasTemplateAncestor) ['has_template_ancestor', '=', false],
    ['display_in_project', '=', true],
  ];

  /// Odoo 20: where [fetchProjects] reads the shifts (tests pass a fake).
  final ShiftService? shiftService;

  TimesheetService({this.shiftService});

  /// Odoo 20: a shift as the timer lists it -- named by its task (only
  /// shifts with one are listed), with the shift's own name, its status and
  /// start underneath, so the shifts of one task can be told apart.
  static ProjectItem timerChoice(ShiftModel shift) {
    final task = shift.task?.name.trim() ?? '';
    final start = shift.start;
    return ProjectItem(
      id: shift.id,
      name: task.isNotEmpty ? task : shift.title,
      // Not repeated when the shift is listed by its own name.
      shiftName: task.isNotEmpty ? shift.title : '',
      projectName: shift.project?.name ?? '',
      stageName: [
        shift.state.label,
        if (start != null) DateFormat('MMM d, h:mm a').format(start),
      ].join(' · '),
      isShift: true,
    );
  }

  /// Starts the timer on a task (Odoo 17-19).
  Future<int?> startTimer(int taskId) => _manualStart(taskId);

  /// Odoo 20: starts the timer on a shift -- Start Timer, the Timesheet
  /// page and the Shift details page all time shifts there.
  Future<int?> startShiftTimer(int slotId) =>
      _manualStart(slotId, shift: true);

  /// Starts the timer on a picked item: a shift (Odoo 20) or a task.
  Future<int?> startTimerOn(ProjectItem item) => item.isShift
      ? startShiftTimer(item.id)
      : startTimer(item.id);

  /// Creates the timesheet line a timer will fill in and, on Odoo 17-19, the
  /// server-side timer for it.
  ///
  /// [taskId] is a task id, or a shift id when [shift] is true (Odoo 20). Returns
  /// the new timesheet line id, or null with [lastError] set (also flagged as
  /// informational when the server lacks a Field Service project).
  Future<int?> _manualStart(int taskId, {bool shift = false}) async {
    lastError = null;
    lastErrorIsInfo = false;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        lastError = 'No active session. Please sign in again.';
        return null;
      }

      final planning = await FsmGateway.isPlanning();
      final int? projectId;
      // Odoo 20 shift: its line goes on the shift, the shift's project and
      // the shift's task, as Odoo logs it. A task (any version) is logged
      // on the task and its project.
      Map<String, dynamic>? slotLink;
      if (planning && shift) {
        slotLink = await PlanningFsmService.slotLineVals(taskId);
        projectId = slotLink?['project_id'] as int?;
        if (projectId == null) {
          lastError =
              'No Field Service project is set up for timesheets. Please ask '
              'your administrator to install the '
              '${RequiredModules.fieldServiceTimesheet.label} module (it '
              'creates the Field Service project) or to set a project with '
              'timesheets enabled.';
          lastErrorIsInfo = true;
          return null;
        }
      } else {
        final tasks = await OdooSessionManager.callKwWithCompany({
          'model': 'project.task',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', taskId],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'project_id'],
            'limit': 1,
          },
        });
        if (tasks is! List || tasks.isEmpty) {
          lastError = 'This task could not be found.';
          return null;
        }
        final projectRaw = tasks[0]['project_id'];
        projectId = projectRaw is List ? (projectRaw[0] as num).toInt() : null;
      }
      if (projectId == null) {
        lastError = 'This task has no project to log time against.';
        return null;
      }

      final today = DateTime.now().toIso8601String().substring(0, 10);

      // On Odoo 20 Planning without the Field-Service/Sale/Timesheet
      // bridge module, `account.analytic.line` has no `planning_slot_id`
      // field at all -- writing it throws "Invalid field" rather than
      // just failing to find a match, so it's left out entirely and the
      // visit's own name is folded into the placeholder description
      // instead, to keep the entry identifiable once `stopTimer` fills
      // in the real one.
      final hasSlotLink =
          slotLink?.containsKey('planning_slot_id') ?? false;
      String placeholderName = '/';
      if (slotLink != null && !hasSlotLink) {
        final visitName = await PlanningFsmService.slotDisplayName(taskId);
        if (visitName != null) placeholderName = visitName;
      }

      final timesheetId = await TimesheetLineWriter.create({
        ...?slotLink,
        if (slotLink == null) 'task_id': taskId,
        'project_id': projectId,
        'date': today,
        'name': placeholderName,
        'user_id': session.userId,
      });

      if (timesheetId == null) {
        lastError = 'Could not create the timesheet entry.';
        return null;
      }
      final tsId = (timesheetId as num).toInt();

      // timer_start must be UTC in 'YYYY-MM-DD HH:MM:SS' format (no T, no Z)
      final dt = DateTime.now().toUtc();
      String pad(int n) => n.toString().padLeft(2, '0');
      final now =
          '${dt.year}-${pad(dt.month)}-${pad(dt.day)} '
          '${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';

      // Odoo 20 has no server-side timer on timesheet lines
      // (`timer.timer` for them fails on the missing `user_timer_id`); the
      // running timer lives in the app (see TimesheetProvider) and the line
      // is filled in when it stops.
      if (!planning) {
        await OdooSessionManager.callKwWithCompany({
          'model': 'timer.timer',
          'method': 'create',
          'args': [
            {
              'res_model': 'account.analytic.line',
              'res_id': tsId,
              if (session.version?.contains('19') == true) ...{
                'parent_res_model': 'project.task',
                'parent_res_id': taskId,
              },
              'user_id': session.userId,
              'timer_start': now,
            },
          ],
          'kwargs': {},
        });
      }

      return tsId;
    } catch (e) {
      lastError = PlanningFsmService.errorText(e);
      return null;
    }
  }

  // ── Stop: call action_timer_stop → wizard → action_save_timesheet ─────────

  /// Finishes a timer: clears its server-side timer (Odoo 17-19) and writes the
  /// elapsed hours and [description] on the timesheet line.
  ///
  /// Elapsed time under a minute is saved as one minute, a negative [timesheetId]
  /// is treated as its absolute value, and an empty description is saved as `/`.
  /// Returns whether the line was updated; on failure [lastError] is set.
  Future<bool> stopTimer({
    required int taskId,
    required int timesheetId,
    required Duration elapsed,
    required String description,
  }) async {
    // Anything under a minute is saved as one minute (Odoo rejects 0).
    elapsed = minimumTimesheet(elapsed);
    lastError = null;
    lastErrorIsInfo = false;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        lastError = 'No active session. Please sign in again.';
        return false;
      }

      final realId = timesheetId < 0 ? -timesheetId : timesheetId;
      final unitAmount = elapsed.inSeconds / 3600.0;

      // Step 1 — find and clear the timer.timer record directly
      // (action_timer_stop opens a wizard in the web UI, doesn't stop via RPC cleanly).
      // Odoo 20 visits never get a server-side timer (the timer lives in the
      // app), so there is nothing to clear there -- and the `timer` model may
      // not even be installed, which would make this lookup fail the save.
      if (!await FsmGateway.isPlanning()) {
        try {
          final timers = await OdooSessionManager.callKwWithCompany({
            'model': 'timer.timer',
            'method': 'search_read',
            'args': [
              [
                ['res_model', '=', 'account.analytic.line'],
                ['res_id', '=', realId],
                ['user_id', '=', session.userId],
              ],
            ],
            'kwargs': {
              'fields': ['id'],
              'limit': 1,
            },
          });

          if (timers is List && timers.isNotEmpty) {
            final timerId = (timers[0]['id'] as num).toInt();
            await OdooSessionManager.callKwWithCompany({
              'model': 'timer.timer',
              'method': 'unlink',
              'args': [
                [timerId],
              ],
              'kwargs': {},
            });
          }
        } catch (_) {
          // A leftover server timer must not block saving the hours below.
        }
      }

      // Step 2 — write unit_amount + description on the analytic line
      await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'write',
        'args': [
          [realId],
          {
            'unit_amount': unitAmount,
            'name': description.isEmpty ? '/' : description,
          },
        ],
        'kwargs': {},
      });

      return true;
    } catch (e) {
      lastError = PlanningFsmService.errorText(e);
      return false;
    }
  }

  // ── Pause/Resume: keep the server-side timer.timer in sync with the
  // app's own pause/resume so Odoo doesn't keep counting while the app
  // shows the timer paused. Planning mode (Odoo 20) never creates a
  // timer.timer record for the line in the first place (see startTimer
  // above), so there's nothing on the server to pause there — these are
  // no-ops in that case.

  /// Returns the id of the user's `timer.timer` record for [timesheetId], or null
  /// when there is none (or no session).
  Future<int?> _findTimerId(int timesheetId) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return null;

    final realId = timesheetId < 0 ? -timesheetId : timesheetId;
    final timers = await OdooSessionManager.callKwWithCompany({
      'model': 'timer.timer',
      'method': 'search_read',
      'args': [
        [
          ['res_model', '=', 'account.analytic.line'],
          ['res_id', '=', realId],
          ['user_id', '=', session.userId],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
        'limit': 1,
      },
    });

    if (timers is! List || timers.isEmpty) return null;
    return (timers[0]['id'] as num).toInt();
  }

  /// Pauses the server-side timer for [timesheetId] so Odoo stops counting.
  ///
  /// Best effort and a no-op on Odoo 20, where no server timer exists.
  Future<void> pauseTimer(int timesheetId) async {
    try {
      if (await FsmGateway.isPlanning()) return;
      final timerId = await _findTimerId(timesheetId);
      if (timerId == null) return;
      await OdooSessionManager.callKwWithCompany({
        'model': 'timer.timer',
        'method': 'action_timer_pause',
        'args': [
          [timerId],
        ],
        'kwargs': {},
      });
    } catch (_) {
      // Best-effort sync — the app's own paused state already reflects the
      // user's intent, so a failure here shouldn't block the UI.
    }
  }

  /// Resumes the server-side timer for [timesheetId] after a pause.
  ///
  /// Best effort and a no-op on Odoo 20, where no server timer exists.
  Future<void> resumeTimer(int timesheetId) async {
    try {
      if (await FsmGateway.isPlanning()) return;
      final timerId = await _findTimerId(timesheetId);
      if (timerId == null) return;
      await OdooSessionManager.callKwWithCompany({
        'model': 'timer.timer',
        'method': 'action_timer_resume',
        'args': [
          [timerId],
        ],
        'kwargs': {},
      });
    } catch (_) {}
  }

  // ── Manual log: create analytic line with explicit hours + date ──────────

  /// Logs [hours] on [date] against [taskId] without running a timer.
  ///
  /// When [shift] is true (Odoo 20) [taskId] is a shift and the time is logged
  /// through its Timesheet logic; otherwise it is logged on the task and its
  /// project. Rejects anything under one minute. Returns whether the entry was
  /// created; on failure [lastError] is set.
  Future<bool> logManual({
    required int taskId,
    required double hours,
    required DateTime date,
    required String description,
    // Odoo 20: [taskId] is a shift (see ProjectItem.isShift).
    bool shift = false,
  }) async {
    // Minimum 1 minute — mirrors Odoo's server-side rejection of a 0 (or
    // negative) unit_amount on hr.timesheet — the UI already blocks this,
    // but guard here too so no future caller can slip through.
    lastError = null;
    lastErrorIsInfo = false;
    if (hours < 1 / 60) {
      lastError = 'Time recorded must be at least 1 minute.';
      return false;
    }
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        lastError = 'No active session. Please sign in again.';
        return false;
      }

      String pad(int n) => n.toString().padLeft(2, '0');
      final dateStr = '${date.year}-${pad(date.month)}-${pad(date.day)}';

      // Odoo 20 shift: logged on the shift, its project and its task --
      // the same logic as a shift's own Timesheet tab.
      if (shift && await FsmGateway.isPlanning()) {
        final error = await PlanningFsmService.createSlotTimesheet(
          slotId: taskId,
          date: dateStr,
          description: description,
          hours: hours,
        );
        if (error != null) {
          lastError = error;
          return false;
        }
        return true;
      }

      // A task (Odoo 17-19): logged on the task and its project.
      final tasks = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', taskId],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'project_id'],
          'limit': 1,
        },
      });
      if (tasks is! List || tasks.isEmpty) {
        lastError = 'This task could not be found.';
        return false;
      }
      final projectRaw = tasks[0]['project_id'];
      final projectId = projectRaw is List
          ? (projectRaw[0] as num).toInt()
          : null;
      if (projectId == null) {
        lastError = 'This task has no project to log time against.';
        return false;
      }

      await TimesheetLineWriter.create({
        'task_id': taskId,
        'project_id': projectId,
        'date': dateStr,
        'unit_amount': hours,
        'name': description.isEmpty ? '/' : description,
        'user_id': session.userId,
      });

      return true;
    } catch (e) {
      lastError = PlanningFsmService.errorText(e);
      return false;
    }
  }

  // ── Cancel: stop timer + delete the analytic line ─────────────────────────

  /// Cancels a running timer: removes its server-side timer record and deletes
  /// the timesheet line created for it.
  ///
  /// Failures are ignored. A negative [timesheetId] is treated as its absolute
  /// value.
  Future<void> cancelTimer({
    required int timesheetId,
    required int taskId,
  }) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return;

      final realId = timesheetId < 0 ? -timesheetId : timesheetId;

      // Unlink the timer.timer record
      final timers = await OdooSessionManager.callKwWithCompany({
        'model': 'timer.timer',
        'method': 'search_read',
        'args': [
          [
            ['res_model', '=', 'account.analytic.line'],
            ['res_id', '=', realId],
            ['user_id', '=', session.userId],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
          'limit': 1,
        },
      });

      if (timers is List && timers.isNotEmpty) {
        final timerId = (timers[0]['id'] as num).toInt();
        await OdooSessionManager.callKwWithCompany({
          'model': 'timer.timer',
          'method': 'unlink',
          'args': [
            [timerId],
          ],
          'kwargs': {},
        });
      }

      // Delete the analytic line
      await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'unlink',
        'args': [
          [realId],
        ],
        'kwargs': {},
      });
    } catch (e) {}
  }
}
