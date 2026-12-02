import 'dart:convert';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../model/employee_filter.dart';
import '../model/employee_model.dart';

/// One page of assignees together with the total number of matches across all pages.
class AssigneePageResult {
  /// Assignees on this page.
  final List<AssigneeModel> assignees;
  /// Total number of matching assignees (all pages).
  final int total;
  const AssigneePageResult({required this.assignees, required this.total});
  /// A result with no assignees.
  static const empty = AssigneePageResult(assignees: [], total: 0);
}

/// Reads assignees (the people or resources work can be assigned to) from Odoo.
///
/// On Odoo 17-19 these are internal users enriched with employee details and
/// photos; on Odoo 20 they are Planning resources.
class AssigneeService {
  /// Fetches one page of assignees matching [search] and [filters].
  ///
  /// [offset] and [limit] select the page. On Odoo 20 the Planning resources are
  /// listed, falling back to the user list when they cannot be read. Request errors
  /// are rethrown so callers can tell a failure from an empty list.
  Future<AssigneePageResult> fetchAssigneesPaged({
    required String search,
    required Set<AssigneeFilterBy> filters,
    required int offset,
    required int limit,
  }) async {
    final session = await OdooSessionManager.getCurrentSession();

    // Odoo 20 Planning: visits are assigned to resources (people with or
    // without a login, and equipment), so the list is the resources -- the
    // same ones Odoo's "Schedule by Resource" shows -- not the user accounts.
    if (await FsmGateway.isPlanning()) {
      final result = await _fetchResourcesPaged(
        search: search,
        filters: filters,
        offset: offset,
        limit: limit,
        userId: session?.userId,
      );
      if (result != null) return result;
    }

    // Odoo 17-19: the same people the web task form's "Assignees" picker
    // offers -- every internal (non-portal) user, active ones by default and
    // the archived ones under the "Archived" filter. Not only the people who
    // already have a Field Service task: that left out everyone who could be
    // assigned but hadn't been yet. No "Unassigned" entry either -- that is a
    // group of tasks, not a person you can assign.
    final archived = filters.contains(AssigneeFilterBy.archived);

    final domain = <dynamic>[
      ['active', '=', !archived],
      ['share', '=', false],
    ];
    // Without this, `active = false` would never match (archived records
    // are filtered out of every search by default).
    final userContext = <String, dynamic>{
      if (archived) 'active_test': false,
    };

    if (filters.contains(AssigneeFilterBy.myDepartment) && session != null) {
      try {
        final empRaw = await OdooSessionManager.callKwWithCompany({
          'model': 'hr.employee',
          'method': 'search_read',
          'args': [[['user_id', '=', session.userId]]],
          'kwargs': {'fields': ['department_id'], 'limit': 1},
        });
        if (empRaw is List && empRaw.isNotEmpty) {
          final deptRaw = empRaw.first['department_id'];
          if (deptRaw is List && deptRaw.isNotEmpty) {
            final deptId = (deptRaw[0] as num).toInt();
            // Get user IDs in this department via hr.employee
            final deptEmps = await OdooSessionManager.callKwWithCompany({
              'model': 'hr.employee',
              'method': 'search_read',
              'args': [[['department_id', '=', deptId], ['user_id', '!=', false]]],
              'kwargs': {'fields': ['user_id']},
            });
            if (deptEmps is List) {
              final userIds = deptEmps
                  .whereType<Map<String, dynamic>>()
                  .map((e) {
                    final u = e['user_id'];
                    return (u is List && u.isNotEmpty)
                        ? (u[0] as num).toInt()
                        : null;
                  })
                  .whereType<int>()
                  .toList();
              domain.add(['id', 'in', userIds]);
            }
          }
        }
      } catch (_) {}
    }

    if (filters.contains(AssigneeFilterBy.myTeam) && session != null) {
      try {
        final empRaw = await OdooSessionManager.callKwWithCompany({
          'model': 'hr.employee',
          'method': 'search_read',
          'args': [[['user_id', '=', session.userId]]],
          'kwargs': {'fields': ['id'], 'limit': 1},
        });
        if (empRaw is List && empRaw.isNotEmpty) {
          final managerId = (empRaw.first['id'] as num).toInt();
          final teamEmps = await OdooSessionManager.callKwWithCompany({
            'model': 'hr.employee',
            'method': 'search_read',
            'args': [[['parent_id', '=', managerId], ['user_id', '!=', false]]],
            'kwargs': {'fields': ['user_id']},
          });
          if (teamEmps is List) {
            final userIds = teamEmps
                .whereType<Map<String, dynamic>>()
                .map((e) {
                  final u = e['user_id'];
                  return (u is List && u.isNotEmpty)
                      ? (u[0] as num).toInt()
                      : null;
                })
                .whereType<int>()
                .toList();
            domain.add(['id', 'in', userIds]);
          }
        }
      } catch (_) {}
    }

    if (search.isNotEmpty) {
      domain.add(['name', 'ilike', search]);
    }


    try {
      final futures = await Future.wait([
        OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'search_count',
          'args': [domain],
          'kwargs': {'context': userContext},
        }),
        OdooSessionManager.callKwWithCompany({
          'model': 'res.users',
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': ['id', 'name', 'email', 'phone'],
            'order': 'name asc',
            'limit': limit,
            'offset': offset,
            'context': userContext,
          },
        }),
      ]);

      final total = (futures[0] as num?)?.toInt() ?? 0;
      final raw = futures[1];
      if (raw is! List) return AssigneePageResult.empty;

      final rawList = raw.whereType<Map<String, dynamic>>().toList();
      final userIds = rawList.map((r) => (r['id'] as num).toInt()).toList();

      // Enrich with job_title, department, and manager from hr.employee
      final empMap = await _fetchEmployeeDetails(userIds);

      final assignees = rawList.map((r) {
        final uid = (r['id'] as num).toInt();
        final emp = empMap[uid];
        return AssigneeModel.fromMap({
          ...r,
          'job_title': emp?['job_title'] ?? '',
          'department': emp?['department'] ?? '',
          'manager': emp?['manager'] ?? '',
        });
      }).toList();

      // Fetch avatars from res.users image_128
      final avatarMap = await _fetchAvatars(userIds);
      final enriched = assignees
          .map((a) => avatarMap.containsKey(a.id)
              ? a.copyWithAvatar(avatarMap[a.id]!)
              : a)
          .toList();

      return AssigneePageResult(assignees: enriched, total: total);
    } catch (_) {
      // Propagate instead of returning an empty page: a failed request used
      // to look exactly like "no assignees" (and be marked as loaded), and
      // a background refresh would have blanked the list on screen. The
      // provider shows its Retry state for a manual load and keeps the
      // current list for a silent one.
      rethrow;
    }
  }

  /// The groups Odoo's "Schedule by Resource" list shows: the "Schedule by
  /// Resource" action (as extended by `sale_planning`) has the domain
  /// `start_datetime != False and end_datetime != False` and groups the
  /// shifts by `resource_ids` -- one group per resource that has a scheduled
  /// shift, plus an "Open Shifts" group for scheduled shifts nobody has.
  /// Null if the grouping can't be read, in which case every resource is
  /// listed.
  Future<({List<int> resourceIds, int openShifts})?> _shiftGroups() async {
    try {
      final r = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'web_read_group',
        'args': [
          [
            ['start_datetime', '!=', false],
            ['end_datetime', '!=', false],
          ],
          ['resource_ids'],
          ['__count'],
        ],
        'kwargs': {'limit': 1000},
      });
      if (r is! Map || r['groups'] is! List) return null;
      final ids = <int>[];
      var open = 0;
      for (final g in (r['groups'] as List).whereType<Map>()) {
        final res = g['resource_ids'];
        if (res is List && res.isNotEmpty && res.first is num) {
          ids.add((res.first as num).toInt());
        } else {
          open += (g['__count'] as num?)?.toInt() ?? 0;
        }
      }
      return (resourceIds: ids, openShifts: open);
    } catch (_) {
      return null;
    }
  }

  /// Odoo 20: the `resource.resource` records behind Planning. Returns null
  /// when they can't be read, so the caller can fall back to the user list.
  Future<AssigneePageResult?> _fetchResourcesPaged({
    required String search,
    required Set<AssigneeFilterBy> filters,
    required int offset,
    required int limit,
    int? userId,
  }) async {
    try {
      final archived = filters.contains(AssigneeFilterBy.archived);
      // Odoo's list groups the shifts by resource and does not hide archived
      // resources, so neither does this list (unless "Archived" is chosen,
      // which shows only those). Hence active_test is off for the lookups.
      final domain = <dynamic>[
        if (archived) ['active', '=', false],
      ];
      if (search.isNotEmpty) domain.add(['name', 'ilike', search]);

      // Odoo's "Schedule by Resource" list (grouped by resource) only has
      // the resources that actually have shifts -- not every resource in the
      // database -- so the app lists exactly those.
      final groups = await _shiftGroups();
      if (groups != null) domain.add(['id', 'in', groups.resourceIds]);

      // "Open Shifts" is listed too (like Odoo's list), but only when no
      // narrowing filter or search excludes it.
      final includeOpen =
          groups != null &&
          groups.openShifts > 0 &&
          !archived &&
          !filters.contains(AssigneeFilterBy.myDepartment) &&
          !filters.contains(AssigneeFilterBy.myTeam) &&
          (search.isEmpty || 'open shifts'.contains(search.toLowerCase()));

      // "My department" / "My team": the resources of those employees.
      Future<void> limitToEmployees(List<dynamic> employeeDomain) async {
        final emps = await OdooSessionManager.callKwWithCompany({
          'model': 'hr.employee',
          'method': 'search_read',
          'args': [employeeDomain],
          'kwargs': {
            'fields': ['resource_id'],
          },
        });
        final ids = <int>[
          if (emps is List)
            for (final e in emps.whereType<Map<String, dynamic>>())
              if (e['resource_id'] is List &&
                  (e['resource_id'] as List).isNotEmpty)
                ((e['resource_id'] as List)[0] as num).toInt(),
        ];
        domain.add(['id', 'in', ids]);
      }

      if ((filters.contains(AssigneeFilterBy.myDepartment) ||
              filters.contains(AssigneeFilterBy.myTeam)) &&
          userId != null) {
        final me = await OdooSessionManager.callKwWithCompany({
          'model': 'hr.employee',
          'method': 'search_read',
          'args': [
            [
              ['user_id', '=', userId],
            ],
          ],
          'kwargs': {
            'fields': ['id', 'department_id'],
            'limit': 1,
          },
        });
        if (me is List && me.isNotEmpty) {
          final row = me.first as Map<String, dynamic>;
          if (filters.contains(AssigneeFilterBy.myDepartment) &&
              row['department_id'] is List &&
              (row['department_id'] as List).isNotEmpty) {
            await limitToEmployees([
              [
                'department_id',
                '=',
                ((row['department_id'] as List)[0] as num).toInt(),
              ],
            ]);
          }
          if (filters.contains(AssigneeFilterBy.myTeam)) {
            await limitToEmployees([
              ['parent_id', '=', (row['id'] as num).toInt()],
            ]);
          }
        }
      }

      final futures = await Future.wait([
        OdooSessionManager.callKwWithCompany({
          'model': 'resource.resource',
          'method': 'search_count',
          'args': [domain],
          'kwargs': {
            'context': {'active_test': false},
          },
        }),
        OdooSessionManager.callKwWithCompany({
          'model': 'resource.resource',
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': ['id', 'name', 'resource_type'],
            // Odoo's group order.
            'order': 'id asc',
            'limit': limit,
            'offset': offset,
            'context': {'active_test': false},
          },
        }),
      ]);
      final resourceTotal = (futures[0] as num?)?.toInt() ?? 0;
      final total = resourceTotal + (includeOpen ? 1 : 0);
      final raw = futures[1];
      if (raw is! List) return null;
      final rows = raw.whereType<Map<String, dynamic>>().toList();
      final ids = rows.map((r) => (r['id'] as num).toInt()).toList();

      // People: contact details, job, department, manager and photo come
      // from the linked employee (equipment has none).
      final byResource = <int, Map<String, dynamic>>{};
      if (ids.isNotEmpty) {
        try {
          final emps = await OdooSessionManager.callKwWithCompany({
            'model': 'hr.employee',
            'method': 'search_read',
            'args': [
              [
                ['resource_id', 'in', ids],
              ],
            ],
            'kwargs': {
              'fields': [
                'id',
                'resource_id',
                'job_title',
                'department_id',
                'parent_id',
                'work_email',
                'work_phone',
                'mobile_phone',
                'image_128',
              ],
              'context': {'active_test': false},
            },
          });
          if (emps is List) {
            for (final e in emps.whereType<Map<String, dynamic>>()) {
              final res = e['resource_id'];
              if (res is List && res.isNotEmpty) {
                byResource[(res[0] as num).toInt()] = e;
              }
            }
          }
        } catch (_) {
          // Contact details are a nicety; the list still works without them.
        }
      }

      String rel(dynamic v) =>
          (v is List && v.length >= 2) ? v[1].toString() : '';
      String str(dynamic v) => (v is String && v != 'false') ? v : '';

      final assignees = <AssigneeModel>[];
      for (final r in rows) {
        final id = (r['id'] as num).toInt();
        final emp = byResource[id];
        final material = r['resource_type'] == 'material';
        var model = AssigneeModel.fromMap({
          'id': id,
          'name': r['name'],
          'email': str(emp?['work_email']),
          'phone': str(emp?['mobile_phone']).isNotEmpty
              ? str(emp?['mobile_phone'])
              : str(emp?['work_phone']),
          'job_title': material ? 'Material' : str(emp?['job_title']),
          'department': rel(emp?['department_id']),
          'manager': rel(emp?['parent_id']),
          'resource_id': id,
          'employee_id': emp?['id'],
          'is_material': material,
        });
        final img = emp?['image_128'];
        if (img is String && img.isNotEmpty && img != 'false') {
          try {
            model = model.copyWithAvatar(base64Decode(img));
          } catch (_) {}
        }
        assignees.add(model);
      }
      // The "Open Shifts" entry closes the list (the last page).
      if (includeOpen && offset + limit >= resourceTotal) {
        assignees.add(
          AssigneeModel.fromMap({
            'id': kOpenShiftsResourceId,
            'name': 'Open Shifts',
            'job_title': 'Unassigned',
            'resource_id': kOpenShiftsResourceId,
          }),
        );
      }
      return AssigneePageResult(assignees: assignees, total: total);
    } catch (_) {
      return null;
    }
  }

  ///fetch users details
  Future<Map<int, Map<String, String>>> _fetchEmployeeDetails(
      List<int> userIds) async {
    if (userIds.isEmpty) return {};
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'hr.employee',
        'method': 'search_read',
        'args': [[['user_id', 'in', userIds]]],
        'kwargs': {
          'fields': ['user_id', 'job_title', 'department_id', 'parent_id'],
        },
      });
      if (result is! List) return {};
      final map = <int, Map<String, String>>{};
      for (final r in result.whereType<Map<String, dynamic>>()) {
        final userRaw = r['user_id'];
        if (userRaw is! List || userRaw.isEmpty) continue;
        final uid = (userRaw[0] as num).toInt();
        final deptRaw = r['department_id'];
        final managerRaw = r['parent_id'];
        map[uid] = {
          'job_title': (r['job_title'] is String && r['job_title'] != 'false')
              ? r['job_title'] as String
              : '',
          'department': (deptRaw is List && deptRaw.length >= 2)
              ? deptRaw[1].toString()
              : '',
          'manager': (managerRaw is List && managerRaw.length >= 2)
              ? managerRaw[1].toString()
              : '',
        };
      }
      return map;
    } catch (_) {
      return {};
    }
  }


  ///fetch the images of the users
  Future<Map<int, List<int>>> _fetchAvatars(List<int> ids) async {
    if (ids.isEmpty) return {};
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'image_128'],
          // An archived assignee still has a photo.
          'context': {'active_test': false},
        },
      });
      if (result is! List) return {};
      final map = <int, List<int>>{};
      for (final r in result.whereType<Map<String, dynamic>>()) {
        final id = (r['id'] as num).toInt();
        final img = r['image_128'];
        if (img is String && img.isNotEmpty && img != 'false') {
          try {
            map[id] = base64Decode(img);
          } catch (_) {}
        }
      }
      return map;
    } catch (_) {
      return {};
    }
  }
}
