import '../../../core/services/fsm_gateway.dart';
import 'dart:developer';

import '../../../core/services/odoo_session_manager.dart';
import '../model/timesheet_entry_model.dart';

class TimesheetListService {
  /// See TaskProvider's identical constant for why 20 -- the pagination
  /// bar (timesheet_list_screen.dart) only shows once totalPages > 1, so
  /// this is what makes it appear exactly above 20 records and stay
  /// hidden at or below.
  static const int pageSize = 20;

  /// Returns [count, entries] for the given page.
  Future<(int, List<TimesheetEntry>)> fetchPaged({
    required int page,
    required String search,
    required TimesheetDateFilter dateFilter,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return (0, <TimesheetEntry>[]);

    final userId = session.userId;
    final planning = await FsmGateway.isPlanning();
    final hasSlotLink = planning && await FsmGateway.hasAnalyticLineSlotLink();
    final domain = await _buildDomain(userId, search, dateFilter);

    try {
      final offset = (page - 1) * pageSize;

      /// Run count and data fetch in parallel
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
              if (hasSlotLink) 'planning_slot_id' else if (!planning) 'task_id',
              'project_id', 'unit_amount', 'date',
            ],
            'order': 'date desc, id desc',
            'limit': pageSize,
            'offset': offset,
          },
        }),
      ]);

      final count = (results[0] as num?)?.toInt() ?? 0;
      final raw = results[1];
      if (raw is! List) return (count, <TimesheetEntry>[]);

      final entries = raw
          .whereType<Map<String, dynamic>>()
          .map((row) {
            /// Odoo 20 lines hang off a visit, not a task: present it in
            /// the task slot the entry model reads.
            if (hasSlotLink) row['task_id'] = row['planning_slot_id'];
            return TimesheetEntry.fromMap(row);
          })
          .toList();

      return (count, entries);
    } catch (e) {
      return (0, <TimesheetEntry>[]);
    }
  }

  Future<List<dynamic>> _buildDomain(
    int userId,
    String search,
    TimesheetDateFilter dateFilter,
  ) async {
    final planning = await FsmGateway.isPlanning();
    final hasSlotLink = planning && await FsmGateway.hasAnalyticLineSlotLink();

    /// Base: FSM tasks only (Odoo 20: lines on a visit), current user's.
    /// Without `planning_slot_id` there's no field left to filter "FSM
    /// visit" lines by at all -- just show every entry this user logged
    /// (still correctly scoped to them, just not restricted to visits
    /// specifically, which matches how those entries were created: see
    /// PlanningFsmService.createSlotTimesheet).
    final domain = planning
        ? <dynamic>[
            if (hasSlotLink) ['planning_slot_id', '!=', false],
            ['user_id', '=', userId],
          ]
        : <dynamic>[
            ['task_id.is_fsm', '=', true],
            ['task_id.project_id', '!=', false],
            if (await OdooSessionManager.hasTaskTemplateAncestorField())
              ['task_id.has_template_ancestor', '=', false],
            ['task_id.display_in_project', '=', true],
            ['user_id', '=', userId],
          ];

    /// Search by task name or description
    if (search.trim().isNotEmpty) {
      final q = search.trim();
      domain.addAll(
        planning
            ? (hasSlotLink
                ? <dynamic>[
                    '|',
                    '|',
                    ['planning_slot_id.partner_id.name', 'ilike', q],
                    ['planning_slot_id.name', 'ilike', q],
                    ['name', 'ilike', q],
                  ]
                : <dynamic>[
                    ['name', 'ilike', q],
                  ])
            : <dynamic>[
                '|',
                ['task_id.name', 'ilike', q],
                ['name', 'ilike', q],
              ],
      );
    }

    /// Date filter
    final dateRange = _dateRange(dateFilter);
    if (dateRange != null) {
      domain.add(['date', '>=', dateRange.$1]);
      domain.add(['date', '<=', dateRange.$2]);
    }

    return domain;
  }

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

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
