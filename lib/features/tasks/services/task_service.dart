import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:path_provider/path_provider.dart';
import '../../../core/exceptions/non_json_response_exception.dart';
import '../../../core/services/device_user_agent.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart';
import '../../../core/services/module_probe.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/timesheet_line_writer.dart';
import '../model/task_filter.dart';
import '../model/task_model.dart';
import 'task_product_service.dart';
import '../../employee/model/employee_model.dart' show resourceLeaf, userLeaf;

/// Extracts the human-readable message from an OdooException.
/// The exception's [error] field is a Map like:
///   {code: 0, message: "Odoo Server Error", data: {name: "...", message: "...", ...}}
String _odooErrorMessage(OdooException e) {
  final err = e.error;
  if (err is Map) {
    final data = err['data'];
    if (data is Map) {
      final msg = data['message']?.toString().trim() ?? '';
      if (msg.isNotEmpty) return msg;
    }
    final topMsg = err['message']?.toString().trim() ?? '';
    if (topMsg.isNotEmpty && topMsg != 'Odoo Server Error') return topMsg;
  }
  return e.message;
}

/// One page of tasks plus the total number of matching tasks on the server.
class TaskPageResult {
  /// The parsed tasks of this page.
  final List<TaskModel> tasks;
  /// Server-side count of all tasks matching the query (not just this page).
  final int total;
  const TaskPageResult({required this.tasks, required this.total});
}

/// The four task buckets shown as tiles on the Assignee detail screen's
/// "Field Service Overview" — mirrors [EmployeeStatsService]'s domains
/// exactly so the list a tile opens always matches the count printed on it.
enum AssigneeTaskBucket { assigned, active, completed, cancelled }

/// Reads and writes Field Service tasks in Odoo.
///
/// On Odoo 17-19 a task is a `project.task`; on Odoo 20 a visit is a `planning.slot`,
/// so most methods delegate to [FsmGateway] / [PlanningFsmService] when the server
/// is Planning-based. Methods return an error string (null on success) or a
/// null/empty value on failure rather than throwing, unless stated otherwise.
class TaskService {
  /// The task list's order: the task created last comes first. `id` is the
  /// creation order and is unique, so pages never overlap or skip a task
  /// (a task list sorted by name put a new task wherever its name fell).
  static const String listOrder = 'id desc';

  /// True when the last [createTimesheet] failure describes an expected
  /// server configuration state (no Field Service project set up yet)
  /// rather than a genuine failure — callers show this as an informational
  /// notice instead of an error. Reset at the start of every call.
  static bool lastCreateTimesheetErrorIsInfo = false;

  /// `project.task.priority` only has 2 choices ('0' Low, '1' High) on every
  /// Odoo version except 19, which has 4 ('0'-'3': Low/Medium/High/Urgent).
  /// Writing a priority outside the connected server's range raises a
  /// server-side ValueError ("Wrong value for project.task.priority") and
  /// rolls back the *entire* write — including any other field (e.g.
  /// allocated_hours) changed in the same save, which is why an unrelated
  /// field could appear to silently revert after saving. Clamp here so
  /// every caller is safe regardless of what the UI offers.
  Future<int> maxPriorityForServer() async {
    if (await FsmGateway.isPlanning()) return 3;
    final session = await OdooSessionManager.getCurrentSession();
    final match = RegExp(r'\d+').firstMatch(session?.version ?? '');
    final majorVersion = match != null ? int.tryParse(match.group(0)!) ?? 0 : 0;
    return majorVersion == 19 ? 3 : 1;
  }

  /// Returns one self-contained Odoo domain expression (a List) per filter.
  /// Multi-term filters (e.g. overdue needs two conditions ANDed) are wrapped
  /// with explicit '&' so they read as a single logical unit when OR-chained.
  ///
  /// [openLeaves] / [closedLeaves] are the shared open / closed definition
  /// (OdooSessionManager.taskClosedDomain) the Dashboard's Active / Completed
  /// tiles count with -- the tiles open this list with these filters, so the
  /// two must never be defined separately.
  List<dynamic> _filterExpr(
    TaskFilterBy f,
    int userId,
    String today,
    String tomorrow,
    String weekEnd, {
    required List<dynamic> openLeaves,
    required List<dynamic> closedLeaves,
  }) {
    switch (f) {
      // Exactly what the Dashboard's Active / Completed tiles count (they
      // open this list with these filters): one shared definition, see
      // OdooSessionManager.taskClosedDomain.
      case TaskFilterBy.openTasks:
        return openLeaves;
      case TaskFilterBy.closedTasks:
        return closedLeaves;
      case TaskFilterBy.myTasks:
        return [
          [
            'user_ids',
            'in',
            [userId],
          ],
        ];
      case TaskFilterBy.unassigned:
        return [
          ['user_ids', '=', false],
        ];
      case TaskFilterBy.archived:

        // Odoo implicitly filters `active = true` whenever a domain doesn't
        // mention `active` at all — that's why archived tasks (soft-deleted
        // via `archiveTask()`, which just sets `active = false`) never show
        // up anywhere in this screen. Selecting this filter explicitly asks
        // for the opposite so archived tasks become browsable again.
        return [
          ['active', '=', false],
        ];
      case TaskFilterBy.priorityHigh:
        return [
          ['priority', '=', '3'],
        ];
      case TaskFilterBy.priorityMedium:
        return [
          ['priority', '=', '2'],
        ];
      case TaskFilterBy.priorityNormal:
        return [
          '|',
          ['priority', '=', '0'],
          ['priority', '=', '1'],
        ];
      case TaskFilterBy.withDeadline:
        return [
          ['date_deadline', '!=', false],
        ];
      case TaskFilterBy.overdue:

        // AND of two conditions — wrap with explicit '&'
        return [
          '&',
          ['date_deadline', '!=', false],
          ['date_deadline', '<', today],
        ];
      case TaskFilterBy.dueToday:
        return [
          '&',
          ['date_deadline', '>=', today],
          ['date_deadline', '<', tomorrow],
        ];
      case TaskFilterBy.dueThisWeek:
        return [
          '&',
          ['date_deadline', '>=', today],
          ['date_deadline', '<=', weekEnd],
        ];
    }
  }

  /// AND-chains all per-filter expressions into a single domain fragment.
  /// With N expressions, Odoo needs N-1 '&' operators prepended.
  Future<List<dynamic>> _buildFilterDomain(
    Set<TaskFilterBy> filters,
    int userId,
  ) async {
    final now = DateTime.now();
    final todayDt = DateTime(now.year, now.month, now.day);
    String fmt(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final today = fmt(todayDt);
    final tomorrow = fmt(todayDt.add(const Duration(days: 1)));
    final weekEnd = fmt(todayDt.add(const Duration(days: 7)));
    // Open / Closed exactly as the Dashboard's Active / Completed tiles
    // count them (OdooSessionManager.taskClosedDomain). Never guessed: if the
    // server can't be asked, the load fails and is retried.
    final needsClosing = filters.contains(TaskFilterBy.openTasks) ||
        filters.contains(TaskFilterBy.closedTasks);
    final openLeaves = needsClosing
        ? await OdooSessionManager.taskClosedDomain(closed: false)
        : const <dynamic>[];
    final closedLeaves = needsClosing
        ? await OdooSessionManager.taskClosedDomain(closed: true)
        : const <dynamic>[];

    final exprs = filters
        .map(
          (f) => _filterExpr(
            f,
            userId,
            today,
            tomorrow,
            weekEnd,
            openLeaves: openLeaves,
            closedLeaves: closedLeaves,
          ),
        )
        .toList();

    if (exprs.isEmpty) return [];

    // Single filter — just return its expression
    if (exprs.length == 1) {
      return exprs.first;
    }

    // Multiple filters — prepend (N-1) '&' operators then flatten all expressions
    final result = <dynamic>[
      for (int i = 0; i < exprs.length - 1; i++) '&',
      ...exprs.expand((e) => e),
    ];
    return result;
  }

  /// Explicit read set for `project.task` list/detail requests.
  ///
  /// Requesting no `fields` at all (the previous behaviour) makes Odoo
  /// compute and return *every* field on the model, including this
  /// server's Enterprise `project_enterprise` module's
  /// `dependency_warning`. That field's compute method calls
  /// `self._origin.allow_task_dependencies`, and on a multi-record
  /// search_read that `_origin` isn't a singleton, so Odoo raises
  /// `ValueError: Expected singleton: project.task(...)` for the *whole*
  /// request -- a real row count from search_count sits right next to a
  /// list that silently renders empty, because the failure came from a
  /// field nothing on this screen even uses. Listing exactly the fields
  /// TaskModel.fromMap reads avoids computing that field at all.
  ///
  /// `under_warranty`/`allow_material` and the worksheet fields are gated
  /// behind [includeWarranty]/[includeWorksheet] rather than requested
  /// unconditionally, because they only exist when the corresponding FSM
  /// sub-feature is enabled -- asking for a field the server doesn't have
  /// fails the whole call with "Invalid field", the same way as above.
  ///
  /// `has_template_ancestor`, `has_project_template` and the `_secondary`
  /// report flags used to be listed unconditionally alongside them, which
  /// missed the exact same hazard: verified live against a real Odoo 17
  /// server that none of those four fields exist there at all (they're
  /// newer additions on 18/19), so every request here failed the same
  /// "Invalid field" way -- the task list went empty while the
  /// dashboard's search_count-only totals (which never ask for field
  /// values) stayed correct, making it look like a count mismatch rather
  /// than what it actually was.
  Future<List<String>> _taskReadFields({
    bool includeWarranty = false,
    bool includeWorksheet = false,
  }) async {
    // Odoo 20 reads planning.slot with its own field set (see FsmGateway),
    // so there is no project.task field list to probe for.
    if (await FsmGateway.isPlanning()) return const [];
    final hasTemplateAncestor =
        await OdooSessionManager.hasTaskTemplateAncestorField();
    final hasProjectTemplate = await OdooSessionManager.hasProjectTaskField(
      'has_project_template',
    );
    final hasSendReportSecondary = await OdooSessionManager.hasProjectTaskField(
      'display_send_report_secondary',
    );
    final hasSignReportSecondary = await OdooSessionManager.hasProjectTaskField(
      'display_sign_report_secondary',
    );
    final hasAllowTimesheets = await OdooSessionManager.hasProjectTaskField(
      'allow_timesheets',
    );
    // Odoo 17+: a task marked done keeps its stage, its state says Done.
    final hasState = await OdooSessionManager.hasProjectTaskField('state');

    return [
      'id',
      'name',
      'project_id',
      'stage_id',
      if (hasState) 'state',
      'create_date',
      'partner_id',
      'planned_date_begin',
      'date_deadline',
      'priority',
      'description',
      'allocated_hours',
      'effective_hours',
      'remaining_hours',
      'subtask_effective_hours',
      'total_hours_spent',
      'display_timesheet_timer',
      if (hasAllowTimesheets) 'allow_timesheets',
      'display_mark_as_done_primary',
      'display_mark_as_done_secondary',
      'is_fsm',
      'user_ids',
      'tag_ids',
      'active',
      'parent_id',
      'company_id',
      'sequence',
      'email_cc',
      'date_assign',
      'date_last_stage_update',
      if (hasTemplateAncestor) 'has_template_ancestor',
      if (hasProjectTemplate) 'has_project_template',
      if (hasSendReportSecondary) 'display_send_report_secondary',
      if (hasSignReportSecondary) 'display_sign_report_secondary',
      if (includeWarranty) ...['under_warranty', 'allow_material'],
      if (includeWorksheet) ...[
        'worksheet_template_id',
        'worksheet_count',
        'allow_worksheets',
      ],
    ];
  }

  /// Fetches one page of Field Service tasks and the total match count.
  ///
  /// Builds the domain from [search], [stageFilter] (stage name), [stageIds] and
  /// [filters]; [offset] and [limit] select the page, and [order] the sort. Partner
  /// address, assignee and tag names are added to each task. Throws when the session
  /// is not ready or the request fails, so the provider can retry instead of showing
  /// a false empty list.
  Future<TaskPageResult> fetchTasksPaged({
    String? stageFilter,
    String? search,
    Set<TaskFilterBy> filters = const {},
    List<int> stageIds = const [],
    int offset = 0,
    int limit = 40,
    bool includeWarranty = false,
    bool includeWorksheet = false,

    /// Sort for the page. The list view shows the newest task first
    /// ([listOrder]); the kanban board asks for
    /// `planned_date_begin desc, id desc` so that, if there are more tasks
    /// than it will load, the ones it leaves out are the oldest scheduled
    /// ones (and the unscheduled "None" column -- NULLs sort first on a
    /// descending Postgres order -- is never the part that gets cut).
    /// Odoo 20 visits (planning.slot) keep their own fixed order, see
    /// [FsmGateway.searchTasks].
    String order = listOrder,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    // Session not ready (startup / account switch): report a failure so the
    // provider retries, instead of caching a fake empty list.
    if (session == null) throw StateError('Session not ready');

    final domain = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    if (search != null && search.trim().isNotEmpty) {
      domain.add(['name', 'ilike', search.trim()]);
    }
    if (stageFilter != null && stageFilter != 'All') {
      domain.add(['stage_id.name', 'ilike', stageFilter]);
    }
    if (stageIds.isNotEmpty) {
      domain.add(['stage_id', 'in', stageIds]);
    }

    if (filters.isNotEmpty) {
      final filterClauses = await _buildFilterDomain(filters, session.userId);
      domain.addAll(filterClauses);
    }

    try {
      // Fetch total count and page data in parallel
      final futures = await Future.wait<Object>([
        FsmGateway.countTasks(domain),
        FsmGateway.searchTasks(
          domain,
          fields: await _taskReadFields(
            includeWarranty: includeWarranty,
            includeWorksheet: includeWorksheet,
          ),
          order: order,
          limit: limit,
          offset: offset,
        ),
      ]);

      final total = (futures[0] as num?)?.toInt() ?? 0;
      final result = futures[1];

      if (result is! List) throw StateError('Unexpected task list response');

      final tasks = result.whereType<Map<String, dynamic>>().toList();

      // Enrichment (partner address / assignee names / tag names) is a
      // nice-to-have on top of an already-successful search_read -- it
      // must never be able to turn a real page of tasks into an empty
      // list. Previously a single bad record here (e.g. an unexpected
      // field shape on one of many partners) threw past this point and
      // landed in the catch below, discarding the whole page -- and the
      // count the user actually sees (search_count, computed above) is
      // unaffected by any of this, which is exactly why the dashboard's
      // totals and this screen's "no tasks" could disagree.
      try {
        await _enrichTasks(tasks);
      } catch (_) {}

      // Same reasoning for parsing each row: one malformed task shouldn't
      // drop every other task on the page.
      final parsed = <TaskModel>[];
      for (final t in tasks) {
        try {
          parsed.add(TaskModel.fromMap(t));
        } catch (_) {}
      }

      // The count says there are rows but none came back / parsed: treat as
      // a failed load (retried) rather than showing "No Tasks Found".
      if (parsed.isEmpty && total > 0 && offset == 0) {
        throw StateError('Task rows missing despite count=$total');
      }

      return TaskPageResult(tasks: parsed, total: total);
    } catch (e) {
      // Don't turn a failed request into an empty page: that showed
      // "No Tasks Found" whenever a call hiccuped (network blip, session
      // refresh). Let the provider retry / show its error state instead.
      rethrow;
    }
  }

  /// Fetches the tasks behind one of the Assignee detail screen's overview
  /// tiles (Active / Completed / Assigned / Cancelled) for [userId]. The
  /// domain for each bucket is kept identical to
  /// `EmployeeStatsService.fetchStats` so the list a tile opens always
  /// matches the count printed on it.
  Future<List<TaskModel>> fetchTasksForAssignee({
    required int userId,
    int? resourceId,
    required AssigneeTaskBucket bucket,
    bool includeWarranty = false,
    bool includeWorksheet = false,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final baseDomain = <dynamic>[
      ['is_fsm', '=', true],
      if (resourceId != null) resourceLeaf(resourceId) else userLeaf(userId),
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField(strict: true))
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    // Same state-based test as Odoo's web filters (see _filterExpr).
    final useIsClosed =
        !await FsmGateway.isPlanning() &&
        await OdooSessionManager.hasStateBasedClosing();

    final domain = <dynamic>[
      ...baseDomain,
      ...switch (bucket) {
        AssigneeTaskBucket.assigned => <dynamic>[],
        AssigneeTaskBucket.completed when useIsClosed => [
            ['state', '=', '1_done'],
          ],
        AssigneeTaskBucket.cancelled when useIsClosed => [
            ['state', '=', '1_canceled'],
          ],
        AssigneeTaskBucket.active when useIsClosed => [
            OdooSessionManager.taskClosedLeaf(false),
          ],
        AssigneeTaskBucket.completed => [
          '|',
          ['stage_id.name', 'ilike', 'done'],
          ['stage_id.name', 'ilike', 'complete'],
        ],
        AssigneeTaskBucket.cancelled => [
          ['stage_id.name', 'ilike', 'cancel'],
        ],
        AssigneeTaskBucket.active => [
          '!',
          '|',
          '|',
          ['stage_id.name', 'ilike', 'done'],
          ['stage_id.name', 'ilike', 'complete'],
          ['stage_id.name', 'ilike', 'cancel'],
        ],
      },
    ];

    try {
      final result = await FsmGateway.searchTasks(
        domain,
        fields: await _taskReadFields(
          includeWarranty: includeWarranty,
          includeWorksheet: includeWorksheet,
        ),
        order: 'name asc',
        limit: 200,
      );
      if (result is! List) return [];
      final tasks = result.whereType<Map<String, dynamic>>().toList();
      await _enrichTasks(tasks);

      // One malformed task shouldn't drop every other task in the bucket --
      // same reasoning as fetchTasksPaged above.
      final parsed = <TaskModel>[];
      for (final t in tasks) {
        try {
          parsed.add(TaskModel.fromMap(t));
        } catch (_) {}
      }
      return parsed;
    } catch (e) {
      return [];
    }
  }

  /// Each block below only *decorates* tasks that already came back from
  /// search_read with extra display fields (address / assignee names / tag
  /// names) -- none of it should be able to take the page down. Wrapping
  /// each independently means a bad record in, say, partner data still
  /// lets assignee and tag names resolve normally, instead of one bad
  /// cast anywhere in this method wiping every task on the page (the
  /// caller previously had no try/catch around this call at all).
  Future<void> _enrichTasks(List<Map<String, dynamic>> tasks) async {
    // Resolve partner addresses
    try {
      final partnerIds = tasks
          .map((t) => t['partner_id'])
          .where((v) => v is List && v.isNotEmpty && v[0] is num)
          .map((v) => (v[0] as num).toInt())
          .toSet()
          .toList();

      if (partnerIds.isNotEmpty) {
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', partnerIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'street', 'city', 'country_id', 'phone', 'email'],
          },
        });
        if (partners is List) {
          final map = <int, Map<String, dynamic>>{};
          for (final p in partners.whereType<Map<String, dynamic>>()) {
            final rawId = p['id'];
            if (rawId is! num) continue;
            final id = rawId.toInt();
            final countryRaw = p['country_id'];
            map[id] = {
              'street': p['street'] is String ? p['street'] : '',
              'city': p['city'] is String ? p['city'] : '',
              'country': countryRaw is List && countryRaw.length >= 2
                  ? countryRaw[1].toString()
                  : '',
              'phone': p['phone'] is String ? p['phone'] : '',
              'email': p['email'] is String ? p['email'] : '',
            };
          }
          for (final t in tasks) {
            final raw = t['partner_id'];
            if (raw is List && raw.isNotEmpty && raw[0] is num) {
              final addr = map[(raw[0] as num).toInt()];
              if (addr != null) {
                t['partner_street'] = addr['street'];
                t['partner_city'] = addr['city'];
                t['partner_country'] = addr['country'];
                t['partner_phone'] = addr['phone'];
                t['partner_email'] = addr['email'];
              }
            }
          }
        }
      }
    } catch (_) {}

    // Resolve user names for user_ids (Odoo returns flat int list from search_read)
    try {
      final allUserIds = tasks
          .expand(
            (t) =>
                t['user_ids'] is List ? (t['user_ids'] as List) : <dynamic>[],
          )
          .whereType<int>()
          .toSet()
          .toList();

      if (allUserIds.isNotEmpty) {
        final users = await OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', allUserIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });
        if (users is List) {
          final userMap = <int, String>{};
          for (final u in users.whereType<Map<String, dynamic>>()) {
            final rawId = u['id'];
            if (rawId is! num) continue;
            userMap[rawId.toInt()] = u['name']?.toString() ?? '';
          }
          for (final t in tasks) {
            final ids = t['user_ids'];
            if (ids is List) {
              final names = ids
                  .whereType<int>()
                  .map((id) => userMap[id] ?? '')
                  .where((s) => s.isNotEmpty)
                  .join(', ');
              t['user_names'] = names;
            }
          }
        }
      }
    } catch (_) {}

    // Resolve tag names
    try {
      final allTagIds = tasks
          .expand(
            (t) => t['tag_ids'] is List ? (t['tag_ids'] as List) : <dynamic>[],
          )
          .whereType<int>()
          .toSet()
          .toList();

      if (allTagIds.isNotEmpty) {
        final tags = await OdooSessionManager.callKwWithCompany({
          'model': 'project.tags',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', allTagIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });
        if (tags is List) {
          final tagMap = <int, String>{};
          for (final tag in tags.whereType<Map<String, dynamic>>()) {
            final rawId = tag['id'];
            if (rawId is! num) continue;
            tagMap[rawId.toInt()] = tag['name']?.toString() ?? '';
          }
          for (final t in tasks) {
            final ids = t['tag_ids'];
            if (ids is List) {
              t['tag_names'] = ids
                  .whereType<int>()
                  .map((id) => tagMap[id] ?? '')
                  .where((s) => s.isNotEmpty)
                  .join(', ');
            }
          }
        }
      }
    } catch (_) {}
  }

  /// Fetches up to 200 Field Service tasks sorted by name, optionally narrowed by
  /// [search] and the stage name [stageFilter].
  ///
  /// Adds partner address and tag names. Returns an empty list on any failure.
  Future<List<TaskModel>> fetchTasks({
    String? stageFilter,
    String? search,
    bool includeWarranty = false,
    bool includeWorksheet = false,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];

    final domain = <dynamic>[
      ['is_fsm', '=', true],
      ['project_id', '!=', false],
      if (await OdooSessionManager.hasTaskTemplateAncestorField())
        ['has_template_ancestor', '=', false],
      ['display_in_project', '=', true],
    ];

    if (search != null && search.trim().isNotEmpty) {
      domain.add(['name', 'ilike', search.trim()]);
    }

    if (stageFilter != null && stageFilter != 'All') {
      domain.add(['stage_id.name', 'ilike', stageFilter]);
    }

    try {
      final result = await FsmGateway.searchTasks(
        domain,
        fields: await _taskReadFields(
          includeWarranty: includeWarranty,
          includeWorksheet: includeWorksheet,
        ),
        order: 'name asc',
        limit: 200,
      );

      if (result is! List) return [];

      final tasks = result.whereType<Map<String, dynamic>>().toList();

      // Collect unique partner IDs
      final partnerIds = tasks
          .map((t) => t['partner_id'])
          .where((v) => v is List && v.isNotEmpty)
          .map((v) => (v[0] as num).toInt())
          .toSet()
          .toList();

      final Map<int, Map<String, dynamic>> partnerMap = {};
      if (partnerIds.isNotEmpty) {
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', partnerIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'street', 'city', 'country_id', 'phone', 'email'],
          },
        });

        if (partners is List) {
          for (final p in partners.whereType<Map<String, dynamic>>()) {
            final id = (p['id'] as num).toInt();
            final countryRaw = p['country_id'];
            partnerMap[id] = {
              'street': p['street'] is String ? p['street'] : '',
              'city': p['city'] is String ? p['city'] : '',
              'country': countryRaw is List && countryRaw.length >= 2
                  ? countryRaw[1].toString()
                  : '',
              'phone': p['phone'] is String ? p['phone'] : '',
              'email': p['email'] is String ? p['email'] : '',
            };
          }
        }
      }

      // Collect unique tag IDs across all tasks
      final allTagIds = tasks
          .expand(
            (t) => t['tag_ids'] is List ? (t['tag_ids'] as List) : <dynamic>[],
          )
          .whereType<int>()
          .toSet()
          .toList();

      final Map<int, String> tagMap = {};
      if (allTagIds.isNotEmpty) {
        final tags = await OdooSessionManager.callKwWithCompany({
          'model': 'project.tags',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', allTagIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });
        if (tags is List) {
          for (final tag in tags.whereType<Map<String, dynamic>>()) {
            tagMap[(tag['id'] as num).toInt()] = tag['name']?.toString() ?? '';
          }
        }
      }

      return tasks.map((t) {
        final partnerRaw = t['partner_id'];
        if (partnerRaw is List && partnerRaw.isNotEmpty) {
          final pid = (partnerRaw[0] as num).toInt();
          final addr = partnerMap[pid];
          if (addr != null) {
            t['partner_street'] = addr['street'];
            t['partner_city'] = addr['city'];
            t['partner_country'] = addr['country'];
            t['partner_phone'] = addr['phone'];
            t['partner_email'] = addr['email'];
          }
        }
        final tagIds = t['tag_ids'];
        if (tagIds is List) {
          t['tag_names'] = tagIds
              .whereType<int>()
              .map((id) => tagMap[id] ?? '')
              .where((s) => s.isNotEmpty)
              .join(', ');
        }
        return TaskModel.fromMap(t);
      }).toList();
    } catch (e) {
      return [];
    }
  }

  /// Loads one task by [id], including archived ones, with its partner address and
  /// assignee and tag names. Returns null when it is not found or the request fails.
  Future<TaskModel?> fetchTaskById(
    int id, {
    bool includeWarranty = false,
    bool includeWorksheet = false,
  }) async {
    try {
      final result = await FsmGateway.searchTasks(
        // A domain that never mentions `active` gets Odoo's implicit
        // `active = true` filter bolted on, so an archived task's own id
        // would otherwise never be found here (e.g. on pull-to-refresh
        // after opening it from the Archived filter) — state it
        // explicitly so both active and archived tasks resolve.
        [
          ['id', '=', id],
          [
            'active',
            'in',
            [true, false],
          ],
        ],
        fields: await _taskReadFields(
          includeWarranty: includeWarranty,
          includeWorksheet: includeWorksheet,
        ),
        limit: 1,
      );

      if (result is! List || result.isEmpty) return null;
      final t = Map<String, dynamic>.from(result.first as Map);

      final partnerRaw = t['partner_id'];
      if (partnerRaw is List && partnerRaw.isNotEmpty) {
        final pid = (partnerRaw[0] as num).toInt();
        final partners = await OdooSessionManager.callKwWithCompany({
          'model': 'res.partner',
          'method': 'search_read',
          'args': [
            [
              ['id', '=', pid],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'street', 'city', 'country_id', 'phone', 'email'],
            'limit': 1,
          },
        });
        if (partners is List && partners.isNotEmpty) {
          final p = partners.first as Map<String, dynamic>;
          final countryRaw = p['country_id'];
          t['partner_street'] = p['street'] is String ? p['street'] : '';
          t['partner_city'] = p['city'] is String ? p['city'] : '';
          t['partner_country'] = countryRaw is List && countryRaw.length >= 2
              ? countryRaw[1].toString()
              : '';
          t['partner_phone'] = p['phone'] is String ? p['phone'] : '';
          t['partner_email'] = p['email'] is String ? p['email'] : '';
        }
      }

      // Resolve user names
      final userIds = t['user_ids'];
      if (userIds is List && userIds.isNotEmpty) {
        final ids = userIds.whereType<int>().toList();
        if (ids.isNotEmpty) {
          final users = await OdooSessionManager.callKwWithCompany({
            'model': 'res.users',
            'method': 'search_read',
            'args': [
              [
                ['id', 'in', ids],
              ],
            ],
            'kwargs': {
              'fields': ['id', 'name'],
            },
          });
          if (users is List) {
            final userMap = <int, String>{};
            for (final u in users.whereType<Map<String, dynamic>>()) {
              userMap[(u['id'] as num).toInt()] = u['name']?.toString() ?? '';
            }
            t['user_names'] = ids
                .map((id) => userMap[id] ?? '')
                .where((s) => s.isNotEmpty)
                .join(', ');
          }
        }
      }

      // Resolve tag names
      final tagIds = t['tag_ids'];
      if (tagIds is List && tagIds.isNotEmpty) {
        final ids = tagIds.whereType<int>().toList();
        final tags = await OdooSessionManager.callKwWithCompany({
          'model': 'project.tags',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', ids],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });
        if (tags is List) {
          t['tag_names'] = tags
              .whereType<Map<String, dynamic>>()
              .map((tag) => tag['name']?.toString() ?? '')
              .where((s) => s.isNotEmpty)
              .join(', ');
        }
      }

      return TaskModel.fromMap(t);
    } catch (e) {
      return null;
    }
  }

  /// Returns the sub-tasks of [taskId] as raw maps, with an added `user_names` string.
  ///
  /// Odoo 20 visits have none.
  Future<List<Map<String, dynamic>>> fetchSubtasks(int taskId) async {
    // Odoo 20 visits have no sub-tasks.
    if (await FsmGateway.isPlanning()) return [];
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [
          [
            ['parent_id', '=', taskId],
          ],
        ],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'stage_id',
            'user_ids',
            'date_deadline',
            'priority',
          ],
          'order': 'name asc',
        },
      });
      if (result is! List) return [];
      final tasks = result.whereType<Map<String, dynamic>>().toList();

      // Resolve user names for subtasks
      final allUserIds = tasks
          .expand(
            (t) =>
                t['user_ids'] is List ? (t['user_ids'] as List) : <dynamic>[],
          )
          .whereType<int>()
          .toSet()
          .toList();

      if (allUserIds.isNotEmpty) {
        final users = await OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'search_read',
          'args': [
            [
              ['id', 'in', allUserIds],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'name'],
          },
        });
        if (users is List) {
          final userMap = <int, String>{};
          for (final u in users.whereType<Map<String, dynamic>>()) {
            userMap[(u['id'] as num).toInt()] = u['name']?.toString() ?? '';
          }
          for (final t in tasks) {
            final ids = t['user_ids'];
            if (ids is List) {
              t['user_names'] = ids
                  .whereType<int>()
                  .map((id) => userMap[id] ?? '')
                  .where((s) => s.isNotEmpty)
                  .join(', ');
            }
          }
        }
      }

      return tasks;
    } catch (e) {
      return [];
    }
  }

  /// Returns true if the current user is an FSM manager or HR manager —
  /// meaning they can pick any employee on a timesheet line.
  /// Regular FSM users can only log time for themselves.
  Future<bool> canSelectAnyEmployee() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return false;
      final userId = session.userId;
      // Odoo 18+ has_group takes (uid, xml_id); older versions just (xml_id)
      final majorVersion =
          int.tryParse(
            (session.version ?? '')
                .replaceAll(RegExp(r'[^0-9]'), '')
                .substring(
                  0,
                  2 > (session.version ?? '').length
                      ? (session.version ?? '').length
                      : 2,
                ),
          ) ??
          0;
      Future<bool> hasGroup(String xmlId) async {
        try {
          final args = majorVersion >= 18 ? [userId, xmlId] : [xmlId];
          final result = await OdooSessionManager.callKwWithCompany({
            'model': 'res.users',
            'method': 'has_group',
            'args': args,
            'kwargs': {},
          });
          return result == true;
        } catch (_) {
          return false;
        }
      }

      final isFsmManager = await FsmGateway.isPlanning()
          ? await hasGroup('planning.group_planning_manager')
          : await hasGroup('industry_fsm.group_fsm_manager');
      if (isFsmManager) return true;
      final isHrManager = await hasGroup('hr.group_hr_manager');
      return isHrManager;
    } catch (_) {
      return false;
    }
  }

  /// Reads a picker list (`{id, name, ...}` rows) straight from Odoo — there
  /// is no cache, so a form always shows what the server holds *right now*
  /// for the active company. Returns an empty list when the call fails so
  /// the form still opens.
  ///
  /// [singleCompany] pins the request to just the selected company, for
  /// company-owned records (projects, their stages) that Odoo refuses to
  /// use from another company.
  Future<List<Map<String, dynamic>>> _liveList({
    required String model,
    List<dynamic> domain = const [],
    List<String> fields = const ['id', 'name'],
    String order = 'name asc',
    int? limit,
    bool singleCompany = false,
  }) async {
    try {
      final payload = <String, dynamic>{
        'model': model,
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': fields,
          'order': order,
          if (limit != null) 'limit': limit,
        },
      };
      final dynamic result;
      if (singleCompany) {
        final companyId = await OdooSessionManager.getSelectedCompanyId();
        if (companyId == null) return [];
        result = await OdooSessionManager.callKwWithCompany(
          payload,
          companyId: companyId,
          allowedCompanyIds: [companyId],
        );
      } else {
        result = await OdooSessionManager.callKwWithCompany(payload);
      }
      if (result is! List) return [];
      return result.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return [];
    }
  }

  /// Fetches all active employees (id + name). Used when the user is a manager.
  Future<List<Map<String, dynamic>>> fetchEmployees() => _liveList(
    model: 'hr.employee',
    domain: [
      ['active', '=', true],
    ],
    fields: ['id', 'name', 'user_id'],
    limit: 200,
  );

  /// Returns the hr.employee record linked to the current user, or null.
  Future<Map<String, dynamic>?> fetchCurrentEmployee() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return null;
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'hr.employee',
        'method': 'search_read',
        'args': [
          [
            ['user_id', '=', session.userId],
            ['active', '=', true],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'limit': 1,
        },
      });
      if (result is! List || result.isEmpty) return null;
      return result.first as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Returns the timesheet lines (`account.analytic.line`) logged on [taskId], oldest first.
  ///
  /// On Odoo 20 they are read through [PlanningFsmService]. Empty on failure.
  Future<List<Map<String, dynamic>>> fetchTimesheets(int taskId) async {
    if (await FsmGateway.isPlanning()) {
      return PlanningFsmService.slotTimesheets(taskId);
    }
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'search_read',
        'args': [
          [
            ['task_id', '=', taskId],
          ],
        ],
        'kwargs': {
          'fields': [
            'id',
            'date',
            'name',
            'unit_amount',
            'user_id',
            'employee_id',
          ],
          'order': 'date asc',
        },
      });
      if (result is! List) return [];
      return result.whereType<Map<String, dynamic>>().toList();
    } catch (e) {
      return [];
    }
  }

  /// Creates a new timesheet entry. Returns null on success or an error string.
  Future<String?> createTimesheet({
    required int taskId,
    required String date,
    required String description,
    required double hours,
    int? employeeId,
  }) async {
    // Mirrors Odoo's server-side rejection of a 0 (or negative) unit_amount
    // on hr.timesheet — the UI already blocks this, but guard here too so
    // no future caller can slip a zero through.
    lastCreateTimesheetErrorIsInfo = false;
    if (hours <= 0) return 'Hours must be greater than 0.';
    if (await FsmGateway.isPlanning()) {
      if (await PlanningFsmService.timesheetProjectId() == null) {
        lastCreateTimesheetErrorIsInfo = true;
        return 'Timesheets aren\'t set up for Field Service on this server '
            'yet (no Field Service project configured). Ask your '
            'administrator to enable it.';
      }
      return PlanningFsmService.createSlotTimesheet(
        slotId: taskId,
        date: date,
        description: description,
        hours: hours,
        employeeId: employeeId,
      );
    }
    try {
      final vals = <String, dynamic>{
        'task_id': taskId,
        'date': date,
        'name': description.isEmpty ? '/' : description,
        'unit_amount': hours,
      };
      if (employeeId != null) vals['employee_id'] = employeeId;
      final result = await TimesheetLineWriter.create(vals);
      return (result is num) ? null : 'Failed to create timesheet entry.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Updates a timesheet entry. Returns null on success or an error string.
  Future<String?> updateTimesheet({
    required int entryId,
    String? date,
    String? description,
    double? hours,
    int? employeeId,
  }) async {
    if (hours != null && hours <= 0) return 'Hours must be greater than 0.';
    try {
      final vals = <String, dynamic>{};
      if (date != null) vals['date'] = date;
      if (description != null)
        vals['name'] = description.isEmpty ? '/' : description;
      if (hours != null) vals['unit_amount'] = hours;
      if (employeeId != null) vals['employee_id'] = employeeId;
      if (vals.isEmpty) return null;
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'write',
        'args': [
          [entryId],
          vals,
        ],
        'kwargs': {},
      });
      return (result == true) ? null : 'Failed to update timesheet entry.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Deletes a timesheet entry. Returns null on success or an error string.
  Future<String?> deleteTimesheet(int entryId) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'unlink',
        'args': [
          [entryId],
        ],
        'kwargs': {},
      });
      return (result == true) ? null : 'Failed to delete timesheet entry.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Returns list of [{'id': int, 'name': String}] FSM projects.
  Future<List<Map<String, dynamic>>> fetchProjects() async =>
      (await fetchProjectOptions()).projects;

  /// The Project field of a new task: Field Service projects only (the app
  /// doesn't do anything else), with the one Odoo itself would fill in
  /// already selected.
  Future<ProjectOptions> fetchProjectOptions() async {
    if (await FsmGateway.isPlanning()) {
      return PlanningFsmService.projectChoices();
    }

    final companyId = await OdooSessionManager.getSelectedCompanyId();
    final rows = await _liveList(
      model: 'project.project',
      domain: [
        ['is_fsm', '=', true],
      ],
      fields: ['id', 'name', 'display_name', 'company_id'],
      // Odoo's own project order -- the web picker's, and what its default
      // below is picked by.
      order: 'sequence asc, name asc, id asc',
      limit: 500,
      singleCompany: true,
    );
    // Show Odoo's full label ("Field Service - My US Company"), as the web
    // client does. The bare `name` is just "Field Service" for every
    // company's Field Service project, so the picker couldn't tell them apart.
    final projects = [
      for (final r in rows)
        {
          ...r,
          'name': (r['display_name'] is String &&
                  (r['display_name'] as String).trim().isNotEmpty)
              ? r['display_name']
              : r['name'],
        },
    ];
    return (
      projects: projects,
      preselected: defaultFieldServiceProject(projects, companyId),
    );
  }

  /// The project a new Field Service task starts in, as Odoo's
  /// `default_get` in `fsm_mode` picks it: the first (in project order)
  /// Field Service project of the current company. Each company has its
  /// own "Field Service" project; when none is the current company's, the
  /// first one is still taken, so the field is never left to fill by hand.
  static Map<String, dynamic>? defaultFieldServiceProject(
    List<Map<String, dynamic>> projects,
    int? companyId,
  ) {
    if (projects.isEmpty) return null;
    if (companyId != null) {
      for (final p in projects) {
        final company = p['company_id'];
        if (company is List && company.isNotEmpty && company.first == companyId) {
          return p;
        }
      }
    }
    return projects.first;
  }

  /// Returns list of [{'id': int, 'name': String}] stage types.
  Future<List<Map<String, dynamic>>> fetchStageObjects({int? projectId}) async {
    if (await FsmGateway.isPlanning()) return PlanningFsmService.stages();
    return _classicStages(projectId);
  }

  /// Stage types (`project.task.type`) for Odoo 17-19.
  ///
  /// With [projectId] only that project's stages are returned; otherwise the stages of
  /// Field Service projects, leaving out personal stages when the server has an owner field.
  Future<List<Map<String, dynamic>>> _classicStages(int? projectId) async {
    if (projectId != null) {
      return _liveList(
        model: 'project.task.type',
        domain: [
          ['project_ids', '=', projectId],
        ],
        order: 'sequence asc',
        singleCompany: true,
      );
    }
    // The stages Field Service tasks can be in, as Odoo's Field Service
    // kanban shows them: those of Field Service projects. It used to be every
    // stage in the database -- other projects' stages, and the personal "My
    // Tasks" stages each user has (Inbox, Today, This Week, This Month,
    // Later, Done, Cancelled; they have an owner, `user_id`).
    bool hasOwner;
    try {
      hasOwner = await ModuleProbe.hasField('project.task.type', 'user_id');
    } catch (_) {
      hasOwner = false;
    }
    return _liveList(
      model: 'project.task.type',
      domain: [
        if (hasOwner) ['user_id', '=', false],
        ['project_ids.is_fsm', '=', true],
      ],
      order: 'sequence asc',
      limit: 300,
    );
  }

  /// Profile photos (`res.users.image_128`, the same field the Assignees
  /// screen shows) for [userIds], in one request -- for the kanban cards'
  /// assignee avatars. A user with no photo is simply absent from the result.
  ///
  /// Unlike [_liveList] this throws when the request fails, so the caller can
  /// tell "has no photo" from "couldn't ask" and try again later. Planning
  /// visits (Odoo 20) list their assignees as `res.users` ids too, so one
  /// lookup serves every version; a resource with no login has no user and
  /// no photo, and the card shows initials for it.
  Future<Map<int, Uint8List>> fetchUserAvatars(List<int> userIds) async {
    if (userIds.isEmpty) return {};
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'res.users',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', userIds],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'image_128'],
        // An archived assignee still has a photo on their old tasks.
        'context': {'active_test': false},
      },
    });
    if (result is! List) return {};

    final photos = <int, Uint8List>{};
    for (final row in result.whereType<Map<String, dynamic>>()) {
      final id = row['id'];
      final img = row['image_128'];
      // Odoo sends `false` for "no photo".
      if (id is! num || img is! String || img.isEmpty) continue;
      try {
        photos[id.toInt()] = base64Decode(img);
      } on FormatException {
        // A photo that isn't valid base64 is treated as no photo.
      }
    }
    return photos;
  }

  /// Returns list of [{'id': int, 'name': String}] active internal users.
  Future<List<Map<String, dynamic>>> fetchUsers() => _liveList(
    model: 'res.users',
    domain: [
      ['active', '=', true],
      ['share', '=', false],
    ],
    limit: 200,
  );

  /// Returns customers matching [search], straight from Odoo.
  Future<List<Map<String, dynamic>>> fetchCustomers({
    String search = '',
  }) => _liveList(
    model: 'res.partner',
    domain: [
      if (search.trim().isNotEmpty) ['name', 'ilike', search.trim()],
    ],
    fields: ['id', 'name', 'phone'],
    limit: 100,
  );

  /// Returns list of [{'id': int, 'name': String}] worksheet templates.
  Future<List<Map<String, dynamic>>> fetchWorksheetTemplates() async =>
      await FsmGateway.isPlanning()
      ? <Map<String, dynamic>>[]
      : _liveList(
          model: 'worksheet.template',
          domain: [
            ['active', '=', true],
          ],
          limit: 100,
        );

  /// Returns list of [{'id': int, 'name': String}] project tags.
  Future<List<Map<String, dynamic>>> fetchTags() async =>
      await FsmGateway.isPlanning()
      ? <Map<String, dynamic>>[]
      : _liveList(model: 'project.tags', limit: 200);

  // ------------------------------------------- Odoo 20: plain project tasks
  //
  // On Odoo 20 a visit is a shift; a shift's Task field links it to a plain
  // `project.task` (with `project_forecast`). Creating one of those from the
  // shift form ("Create New", as in the web's Search: Task dialog) needs
  // the real task lookups, not the Planning ones the methods above switch
  // to on Odoo 20. Odoo 17-19 never call these.

  /// The selected project's task stages.
  Future<List<Map<String, dynamic>>> fetchProjectTaskStages(int projectId) =>
      _classicStages(projectId);

  /// Project tags.
  Future<List<Map<String, dynamic>>> fetchProjectTags() =>
      _liveList(model: 'project.tags', limit: 200);

  /// Whether a new task of [projectId] gets the Timesheets section -- the
  /// web task form's own rule: the project uses timesheets
  /// (`allow_timesheets`, which only exists with Timesheets installed) and
  /// the user is a Timesheets user. False whenever it can't be confirmed,
  /// so lines are never offered that the server would refuse.
  Future<bool> projectAllowsTimesheets(int projectId) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'project.project',
        'method': 'read',
        'args': [
          [projectId],
          ['allow_timesheets'],
        ],
        'kwargs': {},
      });
      final allowed =
          rows is List &&
          rows.isNotEmpty &&
          (rows.first as Map)['allow_timesheets'] == true;
      if (!allowed) return false;
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return false;
      final isUser = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'has_group',
        'args': [session.userId, 'hr_timesheet.group_hr_timesheet_user'],
        'kwargs': {},
      });
      return isUser == true;
    } catch (_) {
      return false;
    }
  }

  /// Cached field names of `project.task`, filled on first successful lookup.
  Set<String>? _projectTaskFields;

  /// Returns the field names of `project.task` (cached), or an empty set when they
  /// cannot be read -- callers then send every field they have.
  Future<Set<String>> _projectTaskFieldNames() async {
    final known = _projectTaskFields;
    if (known != null) return known;
    try {
      final info = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'fields_get',
        'args': [],
        'kwargs': {
          'attributes': ['type'],
        },
      });
      if (info is Map && info.isNotEmpty) {
        return _projectTaskFields = {for (final k in info.keys) '$k'};
      }
    } catch (_) {}
    return const {};
  }

  /// Creates a plain `project.task` -- Odoo 20 has no Field Service task, so
  /// there is no `is_fsm`, worksheet or warranty, and only fields the server
  /// really has are sent. Returns the id, or null ([lastCreateError] says
  /// why).
  Future<int?> createOdoo20ProjectTask({
    required String name,
    required int projectId,
    int? stageId,
    List<int> assigneeIds = const [],
    int? partnerId,
    DateTime? deadline,
    double allocatedHours = 0,
    List<int> tagIds = const [],
    String? description,
    int priority = 0,
    /// `account.analytic.line` values (see `PendingTimesheetLine.toVals`),
    /// created with the task like the web form's Timesheets tab.
    List<Map<String, dynamic>> timesheetLines = const [],
  }) async {
    lastCreateError = null;
    try {
      final fields = await _projectTaskFieldNames();
      final vals = <String, dynamic>{'name': name, 'project_id': projectId};
      // (An unknown field list means fields_get failed; the lines are only
      // offered once `allow_timesheets` was read, so the field exists.)
      if (timesheetLines.isNotEmpty &&
          (fields.isEmpty || fields.contains('timesheet_ids'))) {
        vals['timesheet_ids'] = [
          for (final line in timesheetLines) [0, 0, line],
        ];
      }
      void put(String field, dynamic value) {
        if (fields.isEmpty || fields.contains(field)) vals[field] = value;
      }

      if (stageId != null) put('stage_id', stageId);
      if (assigneeIds.isNotEmpty) {
        put('user_ids', [
          [6, 0, assigneeIds],
        ]);
      }
      if (partnerId != null) put('partner_id', partnerId);
      if (deadline != null) {
        final u = deadline.toUtc();
        String two(int n) => n.toString().padLeft(2, '0');
        put(
          'date_deadline',
          '${u.year}-${two(u.month)}-${two(u.day)} '
              '${two(u.hour)}:${two(u.minute)}:00',
        );
      }
      if (allocatedHours > 0) put('allocated_hours', allocatedHours);
      if (tagIds.isNotEmpty) {
        put('tag_ids', [
          [6, 0, tagIds],
        ]);
      }
      final text = description?.trim() ?? '';
      if (text.isNotEmpty) put('description', text);
      if (priority > 0) put('priority', priority.clamp(0, 3).toString());

      return await _createProjectTask(
        vals: vals,
        name: name,
        projectId: projectId,
      );
    } on TimeoutException {
      lastCreateError =
          'The server took too long to respond. Check the task list before trying again.';
      return null;
    } on OdooException catch (e) {
      lastCreateError = _readableAccessError(_odooErrorMessage(e));
      return null;
    } catch (e) {
      lastCreateError = e.toString();
      return null;
    }
  }

  /// The reason the last [createTask] returned null (the server's own message,
  /// a timeout notice, ...), so callers can show something more useful than a
  /// generic "failed". Reset at the start of every call.
  static String? lastCreateError;

  /// How long to wait for the create RPC's reply before treating its outcome
  /// as unknown. Without a bound, a stalled connection leaves the Create
  /// button spinning forever.
  static const Duration _createTimeout = Duration(seconds: 45);

  /// Once the reply is overdue, how much longer to keep checking whether the
  /// server created the task anyway (see [_awaitCreatedTask]), and how often.
  static const Duration _createGrace = Duration(seconds: 75);
  /// How often to check for the task while waiting during the grace period.
  static const Duration _createPollEvery = Duration(seconds: 4);

  /// Creates a new FSM task. Returns the new task id or null on failure
  /// (see [lastCreateError] for why).
  Future<int?> createTask({
    required String name,
    required int projectId,
    int? stageId,
    int? parentId,
    String? deadline,
    List<int> assigneeIds = const [],
    int? partnerId,
    double allocatedHours = 0,
    bool underWarranty = false,
    DateTime? plannedDateBegin,
    DateTime? plannedDateEnd,
    List<int> tagIds = const [],
    int? worksheetTemplateId,
    String? description,
    int priority = 0,
  }) async {
    lastCreateError = null;
    try {
      if (await FsmGateway.isPlanning()) {
        final slotId = await PlanningFsmService.createSlot(
          name: name,
          description: description,
          projectId: projectId,
          stageId: stageId,
          assigneeIds: assigneeIds,
          partnerId: partnerId,
          allocatedHours: allocatedHours,
          underWarranty: underWarranty,
          plannedBegin: plannedDateBegin,
          plannedEnd:
              plannedDateEnd ??
              (deadline == null || deadline.isEmpty
                  ? null
                  : DateTime.tryParse(deadline)),
          priority: priority,
        ).timeout(_createTimeout);
        if (slotId == null) lastCreateError = PlanningFsmService.lastCreateError;
        return slotId;
      }
      // `planned_date_begin`/`date_deadline` are both `fields.Datetime` on
      // the Odoo side, which the ORM always stores/reads as UTC — the web
      // client only ever converts to the user's tz for display. Sending the
      // picked `DateTime`'s own (local) fields verbatim — instead of first
      // converting to UTC — silently mislabels a local wall-clock time as if
      // it already were UTC, so it comes back shifted by the device's UTC
      // offset once Odoo converts it back for display.
      String fmtDt(DateTime d) {
        final utc = d.toUtc();
        return '${utc.year}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')} ${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}:00';
      }

      final vals = <String, dynamic>{
        'name': name,
        'project_id': projectId,
        'is_fsm': true,
      };
      if (parentId != null) vals['parent_id'] = parentId;
      if (priority > 0) {
        final maxPriority = await maxPriorityForServer();
        vals['priority'] = (priority > maxPriority ? maxPriority : priority)
            .toString();
      }
      if (description != null && description.isNotEmpty)
        vals['description'] = description;
      if (stageId != null) vals['stage_id'] = stageId;
      if (plannedDateEnd != null) {
        // `date_deadline` is a Datetime field — sending only the date part
        // (as this used to) truncates the time to midnight, which can even
        // trip Odoo's own `planned_start < planned_end` check if the picked
        // start time is later in the day than midnight.
        vals['date_deadline'] = fmtDt(plannedDateEnd);
      } else if (deadline != null && deadline.isNotEmpty) {
        vals['date_deadline'] = deadline;
      }
      if (assigneeIds.isNotEmpty)
        vals['user_ids'] = [
          [6, 0, assigneeIds],
        ];
      if (partnerId != null) vals['partner_id'] = partnerId;
      if (allocatedHours > 0) vals['allocated_hours'] = allocatedHours;
      if (underWarranty) vals['under_warranty'] = true;
      if (tagIds.isNotEmpty)
        vals['tag_ids'] = [
          [6, 0, tagIds],
        ];
      if (worksheetTemplateId != null)
        vals['worksheet_template_id'] = worksheetTemplateId;
      if (plannedDateBegin != null)
        vals['planned_date_begin'] = fmtDt(plannedDateBegin);

      return await _createProjectTask(
        vals: vals,
        name: name,
        projectId: projectId,
      );
    } on TimeoutException {
      // Reached only when the task could not be found on the server either
      // (see [_createProjectTask]), so it most likely was not created -- but
      // say "check" rather than "retry" in case it lands late.
      lastCreateError =
          'The server took too long to respond. Check the task list before trying again.';
      return null;
    } on OdooException catch (e) {
      lastCreateError = _readableAccessError(_odooErrorMessage(e));
      return null;
    } catch (e) {
      lastCreateError = e.toString();
      return null;
    }
  }

  /// Sends the `project.task` create and returns the new id.
  ///
  /// A slow server is the awkward case: Odoo keeps running `create` (and
  /// commits the task) after the client has stopped waiting, so a timeout --
  /// or a proxy's 502/504 page -- does NOT mean the task wasn't made. Giving
  /// up there showed an error for a task that existed, and the user, trusting
  /// it, would create it a second time. Instead, when the outcome is unknown,
  /// keep waiting for the real reply while looking the task up on the server
  /// ([_awaitCreatedTask]).
  ///
  /// Throws as before when the outcome really is a failure: an
  /// [OdooException] (the server answered with an error, nothing was saved),
  /// or a [TimeoutException] / [NonJsonResponseException] when the task never
  /// turned up.
  Future<int?> _createProjectTask({
    required Map<String, dynamic> vals,
    required String name,
    required int projectId,
  }) async {
    // Newest task id *before* the create. Anything created after it has a
    // bigger id, which identifies our task without trusting the device clock
    // (create_date is server time) and without matching an older task the user
    // happened to give the same name.
    final session = await OdooSessionManager.getCurrentSession();
    final userId = session?.userId;
    final baselineId = userId == null ? null : await _newestTaskId();

    final pending = OdooSessionManager.callKwWithCompany({
      'model': 'project.task',
      'method': 'create',
      'args': [vals],
      'kwargs': {},
    });

    try {
      final result = await pending.timeout(_createTimeout);
      return (result as num?)?.toInt();
    } catch (e) {
      final outcomeUnknown =
          e is TimeoutException || e is NonJsonResponseException;
      if (!outcomeUnknown || userId == null || baselineId == null) rethrow;
      final found = await _awaitCreatedTask(
        pending,
        name: name,
        projectId: projectId,
        userId: userId,
        afterId: baselineId,
      );
      if (found != null) return found;
      rethrow;
    }
  }

  /// After the create RPC's reply is overdue, waits (up to [_createGrace]) for
  /// either the original reply or the task itself to show up on the server.
  ///
  /// * the reply arrives with an id -> that id;
  /// * the reply arrives as an [OdooException] -> thrown (a genuine failure,
  ///   the server rolled it back);
  /// * a poll finds the task -> its id (covers a reply that was lost, e.g. a
  ///   proxy answered 504 while Odoo carried on and committed);
  /// * none of that in time -> null.
  Future<int?> _awaitCreatedTask(
    Future<dynamic> pending, {
    required String name,
    required int projectId,
    required int userId,
    required int afterId,
  }) async {
    var replied = false;
    int? replyId;
    Object? replyError;
    final settled = pending.then<void>(
      (value) {
        replied = true;
        replyId = (value as num?)?.toInt();
      },
      onError: (Object e) {
        replied = true;
        replyError = e;
      },
    );

    final deadline = DateTime.now().add(_createGrace);
    while (DateTime.now().isBefore(deadline)) {
      final tick = Future<void>.delayed(_createPollEvery);
      // Wake as soon as the reply lands instead of sleeping out the tick.
      await (replied ? tick : Future.any<void>([settled, tick]));

      if (replied) {
        final id = replyId;
        if (id != null) return id;
        final error = replyError;
        if (error is OdooException) throw error;
        // Any other failed reply (e.g. an HTML 504) says nothing about
        // whether the server finished -- keep looking for the task itself.
      }

      final found = await _findCreatedTask(
        name: name,
        projectId: projectId,
        userId: userId,
        afterId: afterId,
      );
      if (found != null) return found;
    }
    return null;
  }

  /// Id of the newest `project.task` the user can see (0 when there is none),
  /// or null when it can't be read. See [_createProjectTask].
  Future<int?> _newestTaskId() async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [<dynamic>[]],
        'kwargs': {
          'fields': ['id'],
          'order': 'id desc',
          'limit': 1,
          'context': {'active_test': false},
        },
      }).timeout(const Duration(seconds: 8));
      if (rows is! List) return null;
      if (rows.isEmpty) return 0;
      return (rows.first['id'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  /// The task this user created after [afterId] with this name in this
  /// project, if the server has committed it by now.
  Future<int?> _findCreatedTask({
    required String name,
    required int projectId,
    required int userId,
    required int afterId,
  }) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [
          [
            ['id', '>', afterId],
            ['create_uid', '=', userId],
            ['project_id', '=', projectId],
            ['name', '=', name],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
          'order': 'id desc',
          'limit': 1,
        },
      }).timeout(const Duration(seconds: 10));
      if (rows is! List || rows.isEmpty) return null;
      return (rows.first['id'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  /// Odoo's access errors open with a joke ("Uh-oh! Looks like you have
  /// stumbled upon some top-secret records.") and only name the real problem
  /// further down, so the first line — all the app shows — says nothing. When
  /// the record is simply in another company (the usual cause) say so plainly.
  String _readableAccessError(String message) {
    final lower = message.toLowerCase();
    final isAccess =
        lower.contains('top-secret records') || lower.contains("doesn't have");
    if (!isAccess) return message;

    final what = RegExp(r'access to:\s*\n\s*([^\n(]+)')
            .firstMatch(message)
            ?.group(1)
            ?.trim()
            .toLowerCase() ??
        'record';
    if (lower.contains('multi-company')) {
      return 'The selected $what belongs to a different company. Switch to '
          'that company, or choose one from the current company.';
    }
    return 'You don\'t have access to the selected $what.';
  }

  /// Updates an existing FSM task. Returns null on success, or an error message on failure.
  Future<String?> updateTask({
    required int taskId,
    String? name,
    int? projectId,
    int? stageId,
    List<int>? assigneeIds,
    int? partnerId,
    String? phone,
    double? allocatedHours,
    bool? underWarranty,
    DateTime? plannedDateBegin,
    DateTime? plannedDateEnd,
    List<int>? tagIds,
    int? worksheetTemplateId,
    bool clearWorksheetTemplate = false,
    String? description,
    int? priority,
  }) async {
    if (await FsmGateway.isPlanning()) {
      return PlanningFsmService.updateSlot(
        id: taskId,
        name: name,
        description: description,
        projectId: projectId,
        stageId: stageId,
        assigneeIds: assigneeIds,
        partnerId: partnerId,
        phone: phone,
        allocatedHours: allocatedHours,
        underWarranty: underWarranty,
        plannedBegin: plannedDateBegin,
        plannedEnd: plannedDateEnd,
        priority: priority,
      );
    }
    try {
      // See the matching comment in [createTask] — must convert to UTC
      // before formatting, since Odoo's Datetime fields are always
      // stored/read as UTC regardless of the connected user's timezone.
      String fmtDt(DateTime d) {
        final utc = d.toUtc();
        return '${utc.year}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')} ${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}:00';
      }

      final vals = <String, dynamic>{};
      if (name != null) vals['name'] = name;
      if (projectId != null) vals['project_id'] = projectId;
      if (stageId != null) vals['stage_id'] = stageId;
      if (description != null) vals['description'] = description;
      if (priority != null) {
        final maxPriority = await maxPriorityForServer();
        vals['priority'] = (priority > maxPriority ? maxPriority : priority)
            .toString();
      }
      if (plannedDateEnd != null) {
        vals['date_deadline'] = fmtDt(plannedDateEnd);
      }
      if (assigneeIds != null) {
        vals['user_ids'] = [
          [6, 0, assigneeIds],
        ];
      }
      if (partnerId != null) vals['partner_id'] = partnerId;

      // 'partner_phone' is a computed field on project.task with an inverse
      // that writes back to the linked res.partner's phone — writable directly.
      if (phone != null) vals['partner_phone'] = phone;
      if (allocatedHours != null) vals['allocated_hours'] = allocatedHours;
      if (underWarranty != null) vals['under_warranty'] = underWarranty;
      if (tagIds != null) {
        vals['tag_ids'] = [
          [6, 0, tagIds],
        ];
      }
      if (worksheetTemplateId != null) {
        vals['worksheet_template_id'] = worksheetTemplateId;
      } else if (clearWorksheetTemplate) {
        vals['worksheet_template_id'] = false;
      }
      if (plannedDateBegin != null)
        vals['planned_date_begin'] = fmtDt(plannedDateBegin);

      if (vals.isEmpty) return null;

      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'write',
        'args': [
          [taskId],
          vals,
        ],
        'kwargs': {},
      });
      if (result == true) return null;
      return 'Failed to update task.';
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('planned start date must be before') ||
          errStr.contains('planned_dates_check')) {
        return 'The planned start date must be before the planned end date (which is registered as midnight in your Odoo database planning settings).';
      }
      return errStr;
    }
  }

  /// Starts a visit (Odoo 20 Planning only -- `action_sign_in`). There is no
  /// 17-19 equivalent call site for this: a `project.task` doesn't have a
  /// separate "start" step before it can be marked done.
  Future<String?> startTask(int taskId) async {
    try {
      return await FsmGateway.startTask(taskId);
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Saves a customer signature on a visit (Odoo 20 Planning only -- see
  /// [FsmGateway.signVisit]).
  Future<String?> signVisit(
    int taskId, {
    required String base64Png,
    required String signedBy,
  }) async {
    try {
      return await FsmGateway.signVisit(
        taskId,
        base64Png: base64Png,
        signedBy: signedBy,
      );
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Marks [taskId] as done. Returns null on success or an error message.
  ///
  /// On Odoo 20 it completes the visit through [FsmGateway], holding aside a
  /// hand-added travel fee around the call so it is not doubled. On Odoo 17-19 it
  /// calls `action_fsm_validate`, confirms the "stop running timers" wizard when
  /// Odoo returns it, then writes `state = 1_done`.
  ///
  /// `action_fsm_validate` doesn't always complete outright -- when an
  /// employee has a timesheet timer still running on the task, it instead
  /// returns an `ir.actions.act_window` opening
  /// `project.task.stop.timers.wizard` ("Some employees are still running
  /// their timer for this task. Are you sure you want to continue?") and
  /// waits for its own "Confirm" button (`action_confirm`) before the task
  /// is actually validated server-side. There's no form UI in this app to
  /// show that wizard, so this used to just move on to the `state` write
  /// below regardless -- which sets the *state* field, but never runs the
  /// validation that sets `fsm_done` (what the dashboard's Active/Completed
  /// counts and the task list's Open/Closed filters key off), or the stage
  /// move a completed task normally gets. The task looked "done" (state
  /// showed done, and if a UI happened to read state it agreed) while every
  /// fsm_done-based count and filter still treated it as active.
  Future<String?> markTaskAsDone(int taskId) async {
    if (await FsmGateway.isPlanning()) {
      // Odoo adds its own travel fee on completion: keep a hand-added one
      // from being doubled (see TaskProductService.releaseManualTravelFee).
      final products = TaskProductService();
      final heldFee = await products.releaseManualTravelFee(taskId);
      String? error;
      try {
        error = await FsmGateway.completeTask(taskId);
      } on OdooException catch (e) {
        error = _odooErrorMessage(e);
      } catch (e) {
        error = e.toString();
      }
      await products.restoreTravelFee(
        taskId,
        heldFee,
        completed: error == null,
      );
      return error;
    }
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'action_fsm_validate',
        'args': [
          [taskId],
        ],
        'kwargs': {},
      });

      if (result is Map &&
          result['res_model'] == 'project.task.stop.timers.wizard') {
        final wizardId = result['res_id'];
        if (wizardId is! int) {
          return 'A running timer is blocking this task from being marked '
              'done. Please stop the timer and try again.';
        }
        await OdooSessionManager.callKwWithCompany({
          'model': 'project.task.stop.timers.wizard',
          'method': 'action_confirm',
          'args': [
            [wizardId],
          ],
          'kwargs': {},
        });
      }

      // Belt-and-suspenders: ensures state reflects done even on servers
      // where action_fsm_validate (once past any wizard above) doesn't
      // already set it itself.
      await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'web_save',
        'args': [
          [taskId],
          {'state': '1_done'},
        ],
        'kwargs': {'specification': {}},
      });
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Returns stage names for the stage tabs, ordered by sequence.
  ///
  /// On Odoo 20 these are the fixed labels of the planning states.
  Future<List<String>> fetchStages() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return [];
    if (await FsmGateway.isPlanning()) {
      return PlanningDomain.stageLabelByState.values.toList();
    }
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task.type',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {
          'fields': ['name'],
          'order': 'sequence asc',
        },
      });

      if (result is! List) return [];
      return result
          .whereType<Map<String, dynamic>>()
          .map((e) => e['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
    } catch (e) {
      return [];
    }
  }

  /// Fetches FSM feature flags from Odoo:
  ///  - [worksheetEnabled]: whether "Worksheet Templates" is turned on
  ///  - [warrantyEnabled]: whether "Under Warranty" field is enabled
  ///
  /// Uses `res.config.settings` get_values. Falls back to checking
  /// field existence on `project.task` if the config call fails.
  Future<({bool worksheetEnabled, bool warrantyEnabled})>
  fetchFsmSettings() async {
    bool worksheetEnabled = false;
    bool warrantyEnabled = false;
    if (await FsmGateway.isPlanning()) {
      // Odoo 20 visits carry `under_warranty` once the Field Service
      // timesheet add-on is installed -- show the toggle in that case.
      final slotFields = await FsmGateway.slotFieldNames();
      // Odoo shows Under Warranty (it zeroes billing) only to Planning
      // managers, so the app does too.
      final canSet =
          slotFields.contains('under_warranty') &&
          await FsmGateway.isPlanningManager();
      return (worksheetEnabled: false, warrantyEnabled: canSet);
    }

    // Step 1: probe only the two specific fields — if the module isn't installed
    // Odoo omits the field from the response rather than erroring.
    try {
      final fields = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'fields_get',
        'args': [
          ['under_warranty', 'worksheet_template_id'],
        ],
        'kwargs': {
          'attributes': ['string', 'type'],
        },
      });
      if (fields is Map<String, dynamic>) {
        worksheetEnabled = fields.containsKey('worksheet_template_id');
        warrantyEnabled = fields.containsKey('under_warranty');
        return (
          worksheetEnabled: worksheetEnabled,
          warrantyEnabled: warrantyEnabled,
        );
      }
    } catch (e) {}

    // Step 2: fallback — check res.config.settings with known key variants
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.config.settings',
        'method': 'get_values',
        'args': [],
        'kwargs': {},
      });
      if (result is Map<String, dynamic>) {
        // Try multiple key variants used across Odoo versions
        worksheetEnabled =
            result['group_worksheet'] == true ||
            result['group_fsm_worksheet'] == true ||
            result['module_worksheet'] == true;
        warrantyEnabled =
            result['group_fsm_warranty'] == true ||
            result['module_fsm_warranty'] == true;
      }
    } catch (e) {}

    return (
      worksheetEnabled: worksheetEnabled,
      warrantyEnabled: warrantyEnabled,
    );
  }

  /// The report's mail template id, from what Odoo's `action_send_report`
  /// (Field Service, Odoo 17-19) answered. It answers with one of:
  ///
  ///  * the "Send Field Service Report" compose action -- the template is in
  ///    its `context.default_template_id`. This is the usual answer;
  ///  * that same action wrapped by the report-layout wizard, as
  ///    `context.report_action` -- only for an administrator whose company has
  ///    no report layout yet. The app used to understand ONLY this one, so
  ///    View Report failed for everyone else with "No report action found in
  ///    response";
  ///  * a "There are no reports to send." notification, when the task has
  ///    nothing to report yet (no timesheets).
  ///
  /// Throws an [Exception] with a readable message when there is no report.
  static int reportTemplateIdFrom(dynamic result) {
    if (result is! Map) {
      throw Exception('Odoo did not return a report for this task.');
    }
    if (result['tag'] == 'display_notification') {
      final params = result['params'];
      final message = params is Map ? (params['message']?.toString() ?? '') : '';
      throw Exception(
        message.isNotEmpty ? message : 'There are no reports to send.',
      );
    }
    final context = result['context'];
    if (context is! Map) {
      throw Exception('Odoo did not return a report for this task.');
    }
    final wrapped = context['report_action'];
    final actionContext = wrapped is Map && wrapped['context'] is Map
        ? wrapped['context'] as Map
        : context;
    final templateId = actionContext['default_template_id'];
    if (templateId is num) return templateId.toInt();
    throw Exception('No report template found for this task.');
  }

  /// Downloads the task PDF report from Odoo and saves it locally.
  ///
  /// Returns the saved [File] or null if the report couldn't be generated or downloaded.
  Future<File?> downloadTaskReport(int taskId) async {
    if (await FsmGateway.isPlanning()) {
      return _downloadSlotReport(taskId);
    }
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) {
        throw Exception("Session not found");
      }

      final baseUrl = session.serverUrl;
      final sessionId = session.sessionId;

      // STEP 1 — CALL action_send_report
      //
      // `discard_logo_check` is what Odoo's own web client sends once the
      // report layout is settled: without it, an administrator whose
      // company has no report layout yet is given the layout wizard instead
      // of the report.
      final result = await OdooSessionManager.safeCallKw({
        'model': 'project.task',
        'method': 'action_send_report',
        'args': [
          [taskId],
        ],
        'kwargs': {
          'context': {'discard_logo_check': true},
        },
      });

      // STEP 2-3 — GET THE REPORT'S MAIL TEMPLATE
      final templateId = reportTemplateIdFrom(result);

      // STEP 4 — READ MAIL TEMPLATE
      final template = await OdooSessionManager.safeCallKw({
        'model': 'mail.template',
        'method': 'read',
        'args': [
          [templateId],
        ],
        'kwargs': {},
      });

      if (template == null || template is! List || template.isEmpty) {
        throw Exception("Failed to read mail template $templateId");
      }

      // STEP 5 — REPORT TEMPLATE IDS
      final reportTemplateIds = template[0]['report_template_ids'];
      if (reportTemplateIds == null ||
          reportTemplateIds is! List ||
          reportTemplateIds.isEmpty) {
        throw Exception(
          "No report_template_ids found in mail template $templateId",
        );
      }

      // STEP 6 — REPORT ID
      final reportId = reportTemplateIds[0];

      // STEP 7 — READ REPORT
      final report = await OdooSessionManager.safeCallKw({
        'model': 'ir.actions.report',
        'method': 'read',
        'args': [
          [reportId],
          ['report_name'],
        ],
        'kwargs': {},
      });

      if (report == null || report is! List || report.isEmpty) {
        throw Exception("Failed to read report action $reportId");
      }

      // STEP 8 — REPORT NAME
      final reportName = report[0]['report_name'];
      if (reportName == null || reportName.toString().isEmpty) {
        throw Exception("Report name is empty for report action $reportId");
      }

      // STEP 9 — BUILD REPORT URL
      final reportUrl = '$baseUrl/report/pdf/$reportName/$taskId';

      // STEP 10 — DOWNLOAD PDF
      final response = await http.get(
        Uri.parse(reportUrl),
        headers: {
          'Cookie': 'session_id=$sessionId',
          ...OdooSessionManager.skipSessionRotationHeader,
          'User-Agent': DeviceUserAgent.value,
        },
      );

      if (response.statusCode != 200) {
        throw Exception(
          'Server returned HTTP ${response.statusCode} while downloading report',
        );
      }

      // STEP 11 — SAVE PDF
      final dir = await getApplicationDocumentsDirectory();
      final filePath = '${dir.path}/fsm_report_$taskId.pdf';
      final file = File(filePath);
      await file.writeAsBytes(response.bodyBytes);

      return file;
    } catch (e) {
      rethrow;
    }
  }

  /// Odoo 20 Planning: the intervention PDF report is registered directly
  /// against `planning.slot` (`ir.actions.report`, technical name
  /// `planning_field_service.worksheet_custom`) -- no mail-template/
  /// action_send_report indirection needed, just its `report_name`.
  Future<File?> _downloadSlotReport(int slotId) async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) throw Exception('Session not found');

      // A visit has more than one PDF report (e.g. the "Planning" schedule
      // besides the "Field Service Report"), so ask for the Field Service
      // one by its technical name instead of taking whichever sorts first.
      Future<dynamic> findReport(List<dynamic> extra) =>
          OdooSessionManager.safeCallKw({
            'model': 'ir.actions.report',
            'method': 'search_read',
            'args': [
              [
                ['model', '=', 'planning.slot'],
                ['report_type', '=', 'qweb-pdf'],
                ...extra,
              ],
            ],
            'kwargs': {
              'fields': ['report_name'],
              'limit': 1,
            },
          });

      var report = await findReport([
        ['report_name', '=', 'planning_field_service.worksheet_custom'],
      ]);
      if (report is! List || report.isEmpty) {
        report = await findReport([
          ['name', 'ilike', 'field service'],
        ]);
      }
      if (report is! List || report.isEmpty) {
        throw Exception(
          'No Field Service report is configured for this visit.',
        );
      }
      final reportName = report.first['report_name']?.toString();
      if (reportName == null || reportName.isEmpty) {
        throw Exception('Report name is empty for the intervention report.');
      }

      final reportUrl = '${session.serverUrl}/report/pdf/$reportName/$slotId';
      final response = await http.get(
        Uri.parse(reportUrl),
        headers: {
          'Cookie': 'session_id=${session.sessionId}',
          ...OdooSessionManager.skipSessionRotationHeader,
          'User-Agent': DeviceUserAgent.value,
        },
      );
      if (response.statusCode != 200) {
        throw Exception(
          'Server returned HTTP ${response.statusCode} while downloading report',
        );
      }

      final dir = await getApplicationDocumentsDirectory();
      final filePath = '${dir.path}/fsm_report_$slotId.pdf';
      final file = File(filePath);
      await file.writeAsBytes(response.bodyBytes);
      return file;
    } catch (e) {
      rethrow;
    }
  }

  /// Permanently deletes a task. Returns null on success or an error string.
  Future<String?> deleteTask(int taskId) async {
    if (await FsmGateway.isPlanning()) {
      return PlanningFsmService.deleteSlot(taskId);
    }
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'unlink',
        'args': [
          [taskId],
        ],
        'kwargs': {},
      });
      if (result == true) return null;
      return 'Failed to delete task.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Archives a task (sets active = false). Returns null on success or an error string.
  Future<String?> archiveTask(int taskId) async {
    // Odoo 20 visits can't be archived.
    if (await FsmGateway.isPlanning()) return FsmGateway.unsupportedMessage;
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'write',
        'args': [
          [taskId],
          {'active': false},
        ],
        'kwargs': {},
      });
      if (result == true) return null;
      return 'Failed to archive task.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Unarchives a task (sets active = true). Returns null on success or an error string.
  Future<String?> unarchiveTask(int taskId) async {
    // Odoo 20 visits can't be archived.
    if (await FsmGateway.isPlanning()) return FsmGateway.unsupportedMessage;
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'write',
        'args': [
          [taskId],
          {'active': true},
        ],
        'kwargs': {},
      });
      if (result == true) return null;
      return 'Failed to unarchive task.';
    } on OdooException catch (e) {
      return _odooErrorMessage(e);
    } catch (e) {
      return e.toString();
    }
  }

  /// Calls action_preview_worksheet on the task and returns the preview URL
  /// along with the session cookie string needed to authenticate the webview.
  Future<({String url, String sessionId})> fetchWorksheetPreviewUrl(
    int taskId,
  ) async {
    // Not available on Odoo 20 yet (Phase 1 is view + status only).
    if (await FsmGateway.isPlanning()) {
      throw Exception(FsmGateway.unsupportedMessage);
    }
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) throw Exception('Session not found');

    final result = await OdooSessionManager.safeCallKw({
      'model': 'project.task',
      'method': 'action_preview_worksheet',
      'args': [
        [taskId],
      ],
      'kwargs': {},
    });

    if (result == null || result is! Map) {
      throw Exception('Failed to call action_preview_worksheet');
    }

    final url = result['url'] as String?;
    if (url == null || url.isEmpty) {
      throw Exception('No URL returned from action_preview_worksheet');
    }

    final fullUrl = url.startsWith('http') ? url : '${session.serverUrl}$url';
    return (url: fullUrl, sessionId: session.sessionId);
  }
}
