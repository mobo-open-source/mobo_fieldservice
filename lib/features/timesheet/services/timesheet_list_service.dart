import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart';

import '../../../core/services/odoo_session_manager.dart';
import '../model/timesheet_entry_model.dart';

/// Reads, updates and deletes the current user's timesheet lines
/// (`account.analytic.line`) for the Timesheet tab.
///
/// The domain differs by Odoo version: Odoo 20 (Planning) uses the Field Service
/// project(s), Odoo 17-19 uses `project_id.is_fsm`.
class TimesheetListService {
  /// See TaskProvider's identical constant for why 20 -- the pagination
  /// bar (timesheet_list_screen.dart) only shows once totalPages > 1, so
  /// this is what makes it appear exactly above 20 records and stay
  /// hidden at or below.
  static const int pageSize = 20;

  /// Returns [count, entries] for the given page.
  /// Pass [limit] to override [pageSize] — used when group-by is active to
  /// fetch all records in one request so groups are never split across pages.
  Future<(int, List<TimesheetEntry>)> fetchPaged({
    required int page,
    required String search,
    required TimesheetDateFilter dateFilter,
    int? limit,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return (0, <TimesheetEntry>[]);

    final userId = session.userId;
    final planning = await FsmGateway.isPlanning();
    final hasSlotLink = planning && await FsmGateway.hasAnalyticLineSlotLink();
    final domain = await _buildDomain(userId, search, dateFilter);

    try {
      final effectiveLimit = limit ?? pageSize;
      final offset = limit != null ? 0 : (page - 1) * pageSize;

      // Run count and data fetch in parallel
      final results = await Future.wait([
        OdooSessionManager.callKwWithCompany({
          'model': 'account.analytic.line',
          'method': 'search_count',
          'args': [domain],
          'kwargs': {},
        }),
        OdooSessionManager.callKwWithCompany({
          'model': 'account.analytic.line',
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': [
              'id', 'name',
              // The task is read on every version, Odoo 20 included: a
              // line logged from the web Timesheets app (or created in
              // the backend) hangs off a `project.task` via `task_id`,
              // exactly like on 17-19. It used to be skipped on Odoo 20,
              // so every such entry showed up as "No Task". It sits in
              // the same module (hr_timesheet) as `project_id`, which is
              // read unconditionally right below.
              'task_id',
              if (hasSlotLink) 'planning_slot_id',
              'project_id', 'unit_amount', 'date',
            ],
            'order': 'date desc, id desc',
            'limit': effectiveLimit,
            'offset': offset,
          },
        }),
      ]);

      final count = (results[0] as num?)?.toInt() ?? 0;
      final raw = results[1];
      if (raw is! List) return (count, <TimesheetEntry>[]);

      final entries = raw
          .whereType<Map<String, dynamic>>()
          // Odoo 20 lines logged from a visit hang off the visit
          // (`planning_slot_id`), usually with no task. The visit is kept
          // as its own field (`shiftName`) and the task stays empty, as in
          // the web's Task column -- it used to be put in the task slot, so
          // grouping by task made a group per visit instead of "None".
          .map(TimesheetEntry.fromMap)
          .toList();

      return (count, entries);
    } catch (_) {
      // Let the provider decide. This used to return `(0, [])`, which made a
      // dropped request indistinguishable from "no timesheets": the screen
      // showed an empty list (and marked it as loaded) after any network
      // blip, and a background refresh would have blanked a list that was
      // already on screen. The provider keeps the old data on a silent
      // refresh and shows its Retry state on a user-initiated one.
      rethrow;
    }
  }


  /// Builds the Odoo search domain for the current user.
  ///
  /// Starts from the version-specific base domain, then adds the [search] text
  /// (task name, description and, on Odoo 20 with a shift link, the shift and its
  /// customer) and the date range of [dateFilter].
  Future<List<dynamic>> _buildDomain(
    int userId,
    String search,
    TimesheetDateFilter dateFilter,
  ) async {
    final planning = await FsmGateway.isPlanning();
    final hasSlotLink = planning && await FsmGateway.hasAnalyticLineSlotLink();

    final domain = planning
        ? odoo20BaseDomain(
            userId: userId,
            fieldServiceProjectIds:
                await PlanningFsmService.fieldServiceProjectIds(),
          )
        // Odoo 17-19: the web's own "My Timesheets" (`project_id != False`,
        // `user_id = uid`) on Field Service projects -- decided by the line's
        // project, like the web list filtered on Field Service. It used to go
        // through the line's task instead (FSM task, shown in its project,
        // not from a template), which also dropped lines on subtasks, on
        // template-made tasks and lines with no task, so the app counted
        // fewer than the web (30 vs 34).
        : <dynamic>[
            ['project_id', '!=', false],
            ['project_id.is_fsm', '=', true],
            ['user_id', '=', userId],
          ];

    // Search by task name or description
    if (search.trim().isNotEmpty) {
      final q = search.trim();
      domain.addAll(
        planning
            ? (hasSlotLink
                ? <dynamic>[
                    '|',
                    '|',
                    '|',
                    ['task_id.name', 'ilike', q],
                    ['planning_slot_id.partner_id.name', 'ilike', q],
                    ['planning_slot_id.name', 'ilike', q],
                    ['name', 'ilike', q],
                  ]
                : <dynamic>[
                    // The task name is on screen now, so it is searchable.
                    '|',
                    ['task_id.name', 'ilike', q],
                    ['name', 'ilike', q],
                  ])
            : <dynamic>[
                '|',
                ['task_id.name', 'ilike', q],
                ['name', 'ilike', q],
              ],
      );
    }

    // Date filter
    final dateRange = _dateRange(dateFilter);
    if (dateRange != null) {
      domain.add(['date', '>=', dateRange.$1]);
      domain.add(['date', '<=', dateRange.$2]);
    }

    return domain;
  }

  /// Odoo 20: the user's timesheets on the Field Service project of the
  /// companies in use -- only those. Other projects' lines (Research &
  /// Development, ...) are left out, even when logged on a shift.
  ///
  /// The screen is only reached with Project Forecast - Field Service - Sale
  /// installed (see TimesheetAvailabilityService), which brings the Field
  /// Service project. With none set for the companies, nothing matches:
  /// it used to fall back to every line the user logged.
  static List<dynamic> odoo20BaseDomain({
    required int userId,
    required List<int> fieldServiceProjectIds,
  }) => [
    ['project_id', 'in', fieldServiceProjectIds],
    ['user_id', '=', userId],
  ];

  /// Returns the inclusive `(from, to)` date strings (`YYYY-MM-DD`) for [f], or
  /// null for [TimesheetDateFilter.all]. Weeks run Monday to Sunday.
  (String, String)? _dateRange(TimesheetDateFilter f) {
    final now = DateTime.now();
    switch (f) {
      case TimesheetDateFilter.all:
        return null;
      case TimesheetDateFilter.today:
        final s = _fmt(now);
        return (s, s);
      case TimesheetDateFilter.yesterday:
        final y = now.subtract(const Duration(days: 1));
        final s = _fmt(y);
        return (s, s);
      case TimesheetDateFilter.thisWeek:
        final mon = now.subtract(Duration(days: now.weekday - 1));
        final sun = mon.add(const Duration(days: 6));
        return (_fmt(mon), _fmt(sun));
      case TimesheetDateFilter.thisMonth:
        final start = DateTime(now.year, now.month, 1);
        final end = DateTime(now.year, now.month + 1, 0);
        return (_fmt(start), _fmt(end));
    }
  }

  ///update timesheets
  Future<bool> updateEntry({
    required int id,
    required double hours,
    required DateTime date,
    required String description,
  }) async {
    try {
      String pad(int n) => n.toString().padLeft(2, '0');
      final dateStr = '${date.year}-${pad(date.month)}-${pad(date.day)}';
      await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'write',
        'args': [
          [id],
          {
            'unit_amount': hours,
            'date': dateStr,
            'name': description.isEmpty ? '/' : description,
          }
        ],
        'kwargs': {},
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  ///delete entry
  ///
  /// Deletes the timesheet line [id]. Returns whether the call succeeded.
  Future<bool> deleteEntry(int id) async {
    try {
      await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'unlink',
        'args': [[id]],
        'kwargs': {},
      });
      return true;
    } catch (e) {
      return false;
    }
  }

  /// Formats [d] as `YYYY-MM-DD`, the format Odoo expects for date fields.
  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
