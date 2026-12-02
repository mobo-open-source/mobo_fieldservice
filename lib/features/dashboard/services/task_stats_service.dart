import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/task_stats_model.dart';

/// Computes the field service task counters shown on the dashboard stats grid.
class TaskStatsService {
  /// Fetches field service task counts for the current user.
  /// project.task with is_fsm=true is the Odoo Field Service task model.
  Future<TaskStats> fetchTaskStats() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) {
      return const TaskStats.empty();
    }

    final userId = session.userId;

    // Base domain: field service tasks assigned to this user
    final baseDomain = [
      ['is_fsm', '=', true],
      [
        'user_ids',
        'in',
        [userId],
      ],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    // Active / Completed: the same definition the task list's Open / Closed
    // filters use -- those are what the tiles open, so the number on a tile
    // is the number of tasks it shows (see
    // OdooSessionManager.taskClosedDomain: the task's state on Odoo 17-19,
    // as Odoo's own Open / Closed Tasks filters; the shift's state on 20).
    //
    // They were briefly counted by `fsm_done` instead. Odoo sets that flag
    // only from Field Service's "Mark as done" button and never from the
    // task's state, so tasks set to Done with the state button counted as
    // Active: the tile said Completed 0, the list it opened showed 3.
    final List<dynamic> doneDomain = [
      ...baseDomain,
      ...await OdooSessionManager.taskClosedDomain(closed: true),
    ];
    final List<dynamic> activeDomain = [
      ...baseDomain,
      ...await OdooSessionManager.taskClosedDomain(closed: false),
    ];

    // Run all 4 counts in parallel
    final results = await Future.wait([
      _count(activeDomain),
      _count(baseDomain),
      _count(doneDomain),
      _count([
        ['is_fsm', '=', true],
        ['project_id', '!=', false],
        if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
          ['has_template_ancestor', '=', false],
        ['display_in_project', '=', true],
      ]),
    ]);

    final stats = TaskStats(
      activeTasks: results[0],
      assignedTasks: results[1],
      completedTasks: results[2],
      totalTasks: results[3],
    );

    return stats;
  }

  /// Returns true if [fieldName] exists on [model] in this Odoo instance.
  Future<bool> _fieldExists(String model, String fieldName) async {
    try {
      final result = await OdooSessionManager.safeCallKw({
        'model': model,
        'method': 'fields_get',
        'args': [
          [fieldName],
        ],
        'kwargs': {
          'attributes': ['string'],
        },
      });
      return result is Map && result.containsKey(fieldName);
    } catch (_) {
      return false;
    }
  }

  /// Deliberately lets a failure propagate (instead of swallowing it into a
  /// bare 0) so [TaskStatsProvider.fetch] sees the error and leaves itself
  /// uninitialized -- a transient RPC hiccup on this very first load (e.g.
  /// racing the company/session setup that also runs at cold start) used to
  /// masquerade as "this count really is 0" and, because `fetch()` still
  /// marked itself initialized afterward, stuck the dashboard at those wrong
  /// zeros for the rest of the session with no automatic retry.
  Future<int> _count(List<dynamic> domain) {
    return FsmGateway.countTasks(domain);
  }
}
