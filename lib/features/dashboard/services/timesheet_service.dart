import '../../../core/const/required_modules.dart';
import '../../../core/const/timer_rules.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/project_item_model.dart';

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

  Future<List<ProjectItem>> fetchProjects() async {
    lastError = null;
    lastErrorIsInfo = false;
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final userId = session.userId;

    /// Odoo 20: the visits assigned to me (planning.slot), shaped like tasks.
    if (await FsmGateway.isPlanning()) {
      try {
        final rows = await FsmGateway.searchTasks(
          [
            [
              'user_ids',
              'in',
              [userId],
            ],
          ],
          fields: const ['id', 'name', 'project_id', 'stage_id'],
          limit: 200,
        );
        return rows.map(ProjectItem.fromMap).toList();
      } catch (e) {
        lastError = PlanningFsmService.errorText(e);
        return [];
      }
    }

    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [
          [
            ['is_fsm', '=', true],
            [
              'user_ids',
              'in',
              [userId],
            ],
            ['project_id', '!=', false],
            if (await OdooSessionManager.hasTaskTemplateAncestorField())
              ['has_template_ancestor', '=', false],
            ['display_in_project', '=', true],
          ],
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
      lastError = PlanningFsmService.errorText(e);
      return [];
    }
  }

  Future<int?> startTimer(int taskId) => _manualStart(taskId);

  Future<int?> _manualStart(int taskId) async {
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
      if (planning) {
        projectId = await PlanningFsmService.timesheetProjectId();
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

      /// On Odoo 20 Planning without the Field-Service/Sale/Timesheet
      /// bridge module, `account.analytic.line` has no `planning_slot_id`
      /// field at all -- writing it throws "Invalid field" rather than
      /// just failing to find a match, so it's left out entirely and the
      /// visit's own name is folded into the placeholder description
      /// instead, to keep the entry identifiable once `stopTimer` fills
      /// in the real one.
      final hasSlotLink =
          planning && await FsmGateway.hasAnalyticLineSlotLink();
      String placeholderName = '/';
      if (planning && !hasSlotLink) {
        final visitName = await PlanningFsmService.slotDisplayName(taskId);
        if (visitName != null) placeholderName = visitName;
      }

      final timesheetId = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'create',
        'args': [
          {
            if (hasSlotLink)
              'planning_slot_id': taskId
            else if (!planning)
              'task_id': taskId,
            'project_id': projectId,
            'date': today,
            'name': placeholderName,
            'user_id': session.userId,
          },
        ],
        'kwargs': {},
      });

      if (timesheetId == null) {
        lastError = 'Could not create the timesheet entry.';
        return null;
      }
      final tsId = (timesheetId as num).toInt();

      /// timer_start must be UTC in 'YYYY-MM-DD HH:MM:SS' format (no T, no Z)
      final dt = DateTime.now().toUtc();
      String pad(int n) => n.toString().padLeft(2, '0');
      final now =
          '${dt.year}-${pad(dt.month)}-${pad(dt.day)} '
          '${pad(dt.hour)}:${pad(dt.minute)}:${pad(dt.second)}';

      /// Odoo 20 has no server-side timer on timesheet lines
      /// (`timer.timer` for them fails on the missing `user_timer_id`); the
      /// running timer lives in the app (see TimesheetProvider) and the line
      /// is filled in when it stops.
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

  /// ── Stop: call action_timer_stop → wizard → action_save_timesheet ─────────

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

      /// Step 1 — find and clear the timer.timer record directly
      /// (action_timer_stop opens a wizard in the web UI, doesn't stop via RPC cleanly).
      /// Odoo 20 visits never get a server-side timer (the timer lives in the
      /// app), so there is nothing to clear there -- and the `timer` model may
      /// not even be installed, which would make this lookup fail the save.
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

      /// Step 2 — write unit_amount + description on the analytic line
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

  /// ── Pause/Resume: keep the server-side timer.timer in sync with the
  /// app's own pause/resume so Odoo doesn't keep counting while the app
  /// shows the timer paused. Planning mode (Odoo 20) never creates a
  /// timer.timer record for the line in the first place (see startTimer
  /// above), so there's nothing on the server to pause there — these are
  /// no-ops in that case.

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

  /// ── Manual log: create analytic line with explicit hours + date ──────────

  Future<bool> logManual({
    required int taskId,
    required double hours,
    required DateTime date,
    required String description,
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

      /// Odoo 20 (Planning-based Field Service): share
      /// PlanningFsmService's own project resolution + create logic (and
      /// its specific "no Field Service project configured" message)
      /// instead of re-implementing it separately here — the two used to
      /// drift (e.g. only this copy set `user_id`), which made an entry
      /// created from the global "Add Timesheet" screen behave
      /// differently from one created on a task's own Timesheet tab.
      if (await FsmGateway.isPlanning()) {
        if (await PlanningFsmService.timesheetProjectId() == null) {
          lastError =
              'No Field Service project is set up for timesheets. Please ask '
              'your administrator to install the '
              '${RequiredModules.fieldServiceTimesheet.label} module (it '
              'creates the Field Service project) or to set a project with '
              'timesheets enabled.';
          lastErrorIsInfo = true;
          return false;
        }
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

      await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'create',
        'args': [
          {
            'task_id': taskId,
            'project_id': projectId,
            'date': dateStr,
            'unit_amount': hours,
            'name': description.isEmpty ? '/' : description,
            'user_id': session.userId,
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

  /// ── Cancel: stop timer + delete the analytic line ─────────────────────────

  Future<void> cancelTimer({
    required int timesheetId,
    required int taskId,
  }) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return;

      final realId = timesheetId < 0 ? -timesheetId : timesheetId;

      /// Unlink the timer.timer record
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

      /// Delete the analytic line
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
