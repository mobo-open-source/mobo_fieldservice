import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/task_stats_model.dart';

class TaskStatsService {
  /// Fetches field service task counts for the current user.
  /// project.task with is_fsm=true is the Odoo Field Service task model.
  Future<TaskStats> fetchTaskStats() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) {
      return const TaskStats.empty();
    }

    final userId = session.userId;

    /// Base domain: field service tasks assigned to this user
    final baseDomain = [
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
    ];

    /// Detect which "done/closed" field exists on this Odoo version:
    /// Odoo 16/17 uses fsm_done, Odoo 18/19 uses state='done' or stage fold.
    /// We probe fsm_done first; if absent fall back to stage_id.fold.
    /// Completion is driven by the task's *stage* (the Done stage,
    /// `stage_id.fold`), not the separate `state`/`fsm_done` badge. Only
    /// Odoo 20 planning slots (no stages) keep the state-based check.
    final hasFsmDone = await FsmGateway.isPlanning();

    final List<dynamic> doneDomain = hasFsmDone
        ? [
            ...baseDomain,
            ['fsm_done', '=', true],
          ]
        : [
            ...baseDomain,
            '|',
            ['stage_id.fold', '=', true],
            ['stage_id.name', 'ilike', 'done'],
          ];

    final List<dynamic> activeDomain = hasFsmDone
        ? [
            ...baseDomain,
            ['fsm_done', '=', false],
          ]
        : [
            ...baseDomain,
            '!',
            '|',
            ['stage_id.fold', '=', true],
            ['stage_id.name', 'ilike', 'done'],
          ];

    /// Run all 4 counts in parallel
    final results = await Future.wait([
      _count(activeDomain),
      _count(baseDomain),
      _count(doneDomain),
      _count([
        ['is_fsm', '=', true],
        ['project_id', '!=', false],
        if (await OdooSessionManager.hasTaskTemplateAncestorField())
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
