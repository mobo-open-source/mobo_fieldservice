import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/employee_model.dart';
import '../model/employee_stats_model.dart';

/// Computes an assignee's field service task counts and logged hours.
class EmployeeStatsService {
  /// [resourceId] / [employeeId] are set on Odoo 20, where a visit belongs
  /// to Planning resources rather than to users (see AssigneeModel): the
  /// counts then follow the resource, and the hours follow the employee.
  Future<EmployeeStats> fetchStats(
    int userId, {
    int? resourceId,
    int? employeeId,
  }) async {
    final baseDomain = [
      ['is_fsm', '=', true],
      if (resourceId != null) resourceLeaf(resourceId) else userLeaf(userId),
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    final planning = await FsmGateway.isPlanning();
    // Odoo's state-based Done / Cancelled / open (`is_closed`) when the
    // server has it -- the stage name is only a guess at the same thing.
    final useIsClosed =
        !planning && await OdooSessionManager.hasStateBasedClosing();

    final doneDomain = useIsClosed
        ? [
            ...baseDomain,
            ['state', '=', '1_done'],
          ]
        : [
            ...baseDomain,
            '|',
            ['stage_id.name', 'ilike', 'done'],
            ['stage_id.name', 'ilike', 'complete'],
          ];

    final cancelDomain = useIsClosed
        ? [
            ...baseDomain,
            ['state', '=', '1_canceled'],
          ]
        : [
            ...baseDomain,
            ['stage_id.name', 'ilike', 'cancel'],
          ];

    final activeDomain = useIsClosed
        ? [
            ...baseDomain,
            OdooSessionManager.taskClosedLeaf(false),
          ]
        : [
            ...baseDomain,
            '!',
            '|',
            '|',
            ['stage_id.name', 'ilike', 'done'],
            ['stage_id.name', 'ilike', 'complete'],
            ['stage_id.name', 'ilike', 'cancel'],
          ];
    final now = DateTime.now();
    final monthStart =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-01 00:00:00';

    try {
      final results = await Future.wait([
        _count(baseDomain),
        _count(activeDomain),
        _count(doneDomain),
        _count(cancelDomain),
        _sumHours(
          planning
              ? [
                  ['planning_slot_id', '!=', false],
                  if (resourceId != null)
                    ['employee_id', '=', employeeId ?? 0]
                  else
                    ['user_id', '=', userId],
                ]
              : [
                  ['task_id.is_fsm', '=', true],
                  ['user_id', '=', userId],
                  ['project_id', '!=', false],
                ],
        ),

        // 5 — hours this month
        _sumHours(
          planning
              ? [
                  ['planning_slot_id', '!=', false],
                  if (resourceId != null)
                    ['employee_id', '=', employeeId ?? 0]
                  else
                    ['user_id', '=', userId],
                  ['date', '>=', monthStart],
                ]
              : [
                  ['task_id.is_fsm', '=', true],
                  ['user_id', '=', userId],
                  ['project_id', '!=', false],
                  ['date', '>=', monthStart],
                ],
        ),
      ]);

      return EmployeeStats(
        assignedTasks: results[0] as int,
        activeTasks: results[1] as int,
        completedTasks: results[2] as int,
        cancelledTasks: results[3] as int,
        totalHours: results[4] as double,
        thisMonthHours: results[5] as double,
      );
    } catch (e) {
      return const EmployeeStats.empty();
    }
  }

  /// Counts the tasks matching [domain]; a failure counts as zero.
  Future<int> _count(List<dynamic> domain) async {
    try {
      return await FsmGateway.countTasks(domain);
    } catch (_) {
      return 0;
    }
  }

  /// Sums `unit_amount` (hours) of the timesheet lines matching [domain]; a failure counts as zero.
  Future<double> _sumHours(List<dynamic> domain) async {
    try {
      final r = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': ['unit_amount'],
          'limit': 0,
        },
      });
      if (r is! List) return 0;
      return r.fold<double>(
        0,
        (sum, e) => sum + ((e['unit_amount'] as num?)?.toDouble() ?? 0),
      );
    } catch (_) {
      return 0;
    }
  }
}
