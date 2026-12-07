import 'dart:convert';
import 'dart:typed_data';

import 'package:odoo_rpc/odoo_rpc.dart';

import 'fsm_gateway.dart';
import 'odoo_session_manager.dart';
import 'timesheet_line_writer.dart';

/// A Project picker's choices and the one a new record starts with (`null`:
/// none). The app only does Field Service, so the choices are the Field
/// Service projects and the default is the one Odoo itself would give.
typedef ProjectOptions = ({
  List<Map<String, dynamic>> projects,
  Map<String, dynamic>? preselected,
});

/// Writes and lookups for Field Service on Odoo 20, where a visit is a
/// `planning.slot` (see [FsmGateway]). The task screens keep calling the
/// same `TaskService` / `TimesheetService` methods; on Odoo 20 those hand
/// over to this class.
///
/// Mapping used throughout (task screen -> slot):
///   * project  -> `project_id` when `project_forecast` is installed (it
///     adds that field to the slot, and the web form shows it as "Project"),
///     otherwise `role_id` (Planning role)
///   * stage    -> `state` (New/Planned/In Progress/Done)
///   * title + description -> the slot's note (`name`): first line is the
///     title, the rest the description
///   * assignees (users) -> `resource_ids` (their Planning resources)
///   * deadline -> `end_datetime`, planned start -> `start_datetime`
///   * timesheets -> `account.analytic.line` with `planning_slot_id`, on the
///     company's Field Service project
class PlanningFsmService {
  const PlanningFsmService._();

  /// Maps the stage ids shown in the task UI to `planning.slot` `state` values.
  static const Map<int, String> stateByStageId = {
    1: '1_draft',
    2: '2_published',
    3: '3_in_progress',
    4: '4_completed',
  };

  /// What the stage dropdown offers on Odoo 20 (ids match [stateByStageId]).
  static List<Map<String, dynamic>> stages() => [
    for (final e in PlanningDomain.stageLabelByState.entries)
      {'id': int.parse(e.key.split('_').first), 'name': e.value},
  ];

  // ----------------------------------------------------------- lookups

  /// Whether `planning.slot` has a real `project_id` (added by
  /// `project_forecast`). When it does, the task screens' "Project" is that
  /// project, exactly like the web form; otherwise it falls back to the
  /// Planning role.
  static Future<bool> hasSlotProject() async =>
      (await FsmGateway.slotFieldNames()).contains('project_id');

  /// What the "Project" dropdown offers on Odoo 20: the Field Service
  /// project when the slot has `project_id` (see [projectOptions]),
  /// Planning roles otherwise.
  static Future<ProjectOptions> projectChoices() async => await hasSlotProject()
      ? projectOptions()
      : (projects: await roles(), preselected: null);

  /// Odoo 20: the company's Field Service project -- `planning_project_id`
  /// on the company (Field Service settings, "Project"; the "Field Service"
  /// project out of the box, from `planning_field_service_sale_timesheet`).
  /// It is the project Field Service shifts and their timesheets belong to.
  /// Null when the server has none: that module isn't installed, or the
  /// setting was emptied.
  static Future<Map<String, dynamic>?> fieldServiceProject() async {
    try {
      return await _readFieldServiceProject();
    } catch (_) {
      return null;
    }
  }

  /// [fieldServiceProject], but a failed request throws instead of reading
  /// as "no Field Service project" -- so a dropped request (e.g. while the
  /// company is being switched) isn't taken for a missing module.
  static Future<Map<String, dynamic>?> _readFieldServiceProject() async {
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    if (companyId == null) return null;
    if (!await _companiesHaveProject()) return null;
    final rows = await OdooSessionManager.callKwWithCompany({
      'model': 'res.company',
      'method': 'search_read',
      'args': [
        [
          ['id', '=', companyId],
        ],
      ],
      'kwargs': {
        'fields': ['planning_project_id'],
        'limit': 1,
      },
    });
    if (rows is! List || rows.isEmpty || rows.first is! Map) return null;
    return fieldServiceProjectFrom((rows.first as Map)['planning_project_id']);
  }

  /// Whether companies have a Field Service project (`planning_project_id`)
  /// on this server. Asked first because Odoo fails, and logs, a read that
  /// names an unknown field.
  static Future<bool> _companiesHaveProject() async {
    final info = await OdooSessionManager.callKwWithCompany({
      'model': 'res.company',
      'method': 'fields_get',
      'args': [],
      'kwargs': {
        'allfields': ['planning_project_id'],
        'attributes': ['type'],
      },
    });
    return info is Map && info.containsKey('planning_project_id');
  }

  /// Odoo 20: the Field Service projects of the companies the app is working
  /// in -- the selected company, plus any others ticked in the company
  /// switcher, each with its own `planning_project_id` (the out-of-the-box
  /// "Field Service" project is usually shared by all of them). The
  /// Timesheet screen lists the lines on these projects only.
  ///
  /// Empty when no company has one. Throws when it can't be read, so a
  /// dropped request isn't taken for "no Field Service project".
  static Future<List<int>> fieldServiceProjectIds() async {
    final selected = await OdooSessionManager.getSelectedCompanyId();
    if (selected == null) return const [];
    if (!await _companiesHaveProject()) return const [];
    final companies = OdooSessionManager.allowedContext(
      selected,
      await OdooSessionManager.effectiveAllowedCompanyIds(
        selected: selected,
        stored: await OdooSessionManager.getSelectedAllowedCompanyIds(),
      ),
    );
    final rows = await OdooSessionManager.callKwWithCompany({
      'model': 'res.company',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', companies],
        ],
      ],
      'kwargs': {
        'fields': ['planning_project_id'],
      },
    });
    return projectIdsFrom(rows);
  }

  /// The distinct `planning_project_id`s of `res.company` rows.
  static List<int> projectIdsFrom(dynamic rows) => <int>{
    if (rows is List)
      for (final r in rows)
        if (r is Map)
          if (fieldServiceProjectFrom(r['planning_project_id'])?['id']
              case final int id)
            id,
  }.toList();

  /// `{'id', 'name'}` from the company's `planning_project_id` value
  /// (`[id, display_name]`, or `false` when empty).
  static Map<String, dynamic>? fieldServiceProjectFrom(dynamic ref) {
    if (ref is! List || ref.isEmpty || ref.first is! num) return null;
    return {
      'id': (ref.first as num).toInt(),
      'name': ref.length > 1 ? ref[1].toString() : '',
    };
  }

  /// The Project field of a new shift or task on Odoo 20. The app only does
  /// Field Service, so it offers just the Field Service project, already
  /// selected -- as a new Field Service task gets its Field Service project
  /// on Odoo 17-19. A server without one falls back to every project, with
  /// nothing selected.
  static Future<ProjectOptions> projectOptions() async {
    final fieldService = await fieldServiceProject();
    if (fieldService != null) {
      return (projects: [fieldService], preselected: fieldService);
    }
    return (projects: await projects(), preselected: null);
  }

  /// The projects the web slot form offers in its Project field: every
  /// non-template project of the active company (or shared ones). The
  /// company part comes from the company-scoped call itself.
  static Future<List<Map<String, dynamic>>> projects() async {
    Future<dynamic> read(List<dynamic> domain) =>
        OdooSessionManager.callKwWithCompany({
          'model': 'project.project',
          'method': 'search_read',
          'args': [domain],
          'kwargs': {
            'fields': ['id', 'name', 'display_name'],
            'order': 'name asc',
          },
        });
    try {
      dynamic r;
      try {
        r = await read([
          ['is_template', '=', false],
        ]);
      } catch (_) {
        // A server without project templates has no `is_template`.
        r = await read([]);
      }
      if (r is! List) return [];
      return [
        for (final p in r.whereType<Map<String, dynamic>>())
          {
            ...p,
            'name': (p['display_name'] is String &&
                    (p['display_name'] as String).trim().isNotEmpty)
                ? p['display_name']
                : p['name'],
          },
      ];
    } catch (_) {
      return [];
    }
  }

  /// Planning roles — the "project" dropdown when the slot has no
  /// `project_id` (no `project_forecast`).
  static Future<List<Map<String, dynamic>>> roles() async {
    try {
      final r = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.role',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {
          'fields': ['id', 'name'],
          'order': 'name asc',
        },
      });
      return r is List ? r.whereType<Map<String, dynamic>>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  /// Cached id of the project timesheets are booked on, for [_timesheetProjectCompany].
  static int? _timesheetProject;

  /// The company [_timesheetProject] was found for: each company has its own
  /// Field Service project, so it is looked up again after a switch.
  static int? _timesheetProjectCompany;

  /// The project timesheets are booked on, or null when there is none (or it
  /// can't be read right now).
  static Future<int?> timesheetProjectId() async {
    try {
      return await resolveTimesheetProjectId();
    } catch (_) {
      return null;
    }
  }

  /// [timesheetProjectId], but a failed request throws: only a real "no
  /// project" answers null. Whether timesheets are available is decided on
  /// this, so a request dropped while the company is being switched no
  /// longer reads as "the Field Service - Sale - Timesheet module is not
  /// installed".
  ///
  /// Tries the selected company's own Field Service project
  /// (`planning_project_id`, from the Field-Service/Sale/Timesheet bridge
  /// module) first, then any project with timesheets enabled -- the only
  /// thing an analytic line on a planning slot actually needs.
  static Future<int?> resolveTimesheetProjectId() async {
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    final cached = _timesheetProject;
    if (cached != null && _timesheetProjectCompany == companyId) return cached;

    final fieldService = await _readFieldServiceProject();
    int? project = fieldService?['id'] as int?;
    if (project == null) {
      final projects = await OdooSessionManager.callKwWithCompany({
        'model': 'project.project',
        'method': 'search_read',
        'args': [
          [
            ['allow_timesheets', '=', true],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
          'limit': 1,
        },
      });
      if (projects is List && projects.isNotEmpty) {
        project = (projects.first['id'] as num).toInt();
      }
    }
    if (project != null) {
      _timesheetProject = project;
      _timesheetProjectCompany = companyId;
    }
    return project;
  }

  /// Clears the cached timesheet project so it is looked up again (for example after logout).
  static void reset() {
    _timesheetProject = null;
    _timesheetProjectCompany = null;
  }

  /// Returns the `resource.resource` ids linked to the given user ids, or an empty list when none are found.
  static Future<List<int>> _resourceIds(List<int> userIds) async {
    if (userIds.isEmpty) return [];
    final r = await OdooSessionManager.callKwWithCompany({
      'model': 'resource.resource',
      'method': 'search_read',
      'args': [
        [
          ['user_id', 'in', userIds],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
      },
    });
    return r is List
        ? r.whereType<Map>().map((e) => (e['id'] as num).toInt()).toList()
        : [];
  }

  // ------------------------------------------------------------ errors

  /// Extracts a readable message from [e], preferring the Odoo server error message over the generic RPC wrapper text.
  static String errorText(Object e) {
    if (e is OdooException) {
      final err = e.error;
      if (err is Map) {
        final data = err['data'];
        if (data is Map) {
          final msg = data['message']?.toString().trim() ?? '';
          if (msg.isNotEmpty) return msg;
        }
        final top = err['message']?.toString().trim() ?? '';
        if (top.isNotEmpty && top != 'Odoo Server Error') return top;
      }
      return e.message;
    }
    return e.toString();
  }

  // ------------------------------------------------------------ visits

  /// Formats [d] as a UTC `YYYY-MM-DD HH:MM:00` string, the datetime format Odoo expects.
  static String _utc(DateTime d) {
    final u = d.toUtc();
    String p(int n) => n.toString().padLeft(2, '0');
    return '${u.year}-${p(u.month)}-${p(u.day)} ${p(u.hour)}:${p(u.minute)}:00';
  }

  /// The note holding the title (first line) and description (the rest).
  static String? _note(String? title, String? description) {
    final t = (title ?? '').trim();
    final d = (description ?? '').trim();
    if (t.isEmpty && d.isEmpty) return null;
    return d.isEmpty ? t : (t.isEmpty ? d : '$t\n$d');
  }

  /// Builds the `planning.slot` values map from the given task-screen fields.
  ///
  /// Only non-null arguments are included. Fields that may be missing on the server
  /// (`project_id`, `under_warranty`) are checked against the available slot fields,
  /// and the project falls back to `role_id` when the slot has no `project_id`.
  static Future<Map<String, dynamic>> _values({
    String? name,
    String? description,
    int? projectId,
    int? stageId,
    List<int>? assigneeIds,
    int? partnerId,
    double? allocatedHours,
    bool? underWarranty,
    DateTime? plannedBegin,
    DateTime? plannedEnd,
    int? priority,
  }) async {
    final available = await FsmGateway.slotFieldNames();
    final vals = <String, dynamic>{};
    final note = _note(name, description);
    if (note != null) vals['name'] = note;
    if (projectId != null && projectId > 0) {
      vals[available.contains('project_id') ? 'project_id' : 'role_id'] =
          projectId;
    }
    if (stageId != null && stateByStageId.containsKey(stageId)) {
      vals['state'] = stateByStageId[stageId];
    }
    if (assigneeIds != null) {
      vals['resource_ids'] = [
        [6, 0, await _resourceIds(assigneeIds)],
      ];
    }
    if (partnerId != null) vals['partner_id'] = partnerId;
    if (allocatedHours != null && allocatedHours > 0) {
      vals['allocated_hours'] = allocatedHours;
    }
    if (underWarranty != null && available.contains('under_warranty')) {
      vals['under_warranty'] = underWarranty;
    }
    if (plannedBegin != null) vals['start_datetime'] = _utc(plannedBegin);
    if (plannedEnd != null) vals['end_datetime'] = _utc(plannedEnd);
    if (priority != null) vals['priority'] = priority.clamp(0, 3).toString();
    return vals;
  }

  /// The server's reason for the last failed [createSlot] (e.g. the user may
  /// not create visits — on Odoo 20 that takes Planning administrator rights).
  static String? lastCreateError;

  /// Creates a visit; returns its id, or null on failure.
  static Future<int?> createSlot({
    required String name,
    String? description,
    required int projectId,
    int? stageId,
    List<int> assigneeIds = const [],
    int? partnerId,
    double allocatedHours = 0,
    bool underWarranty = false,
    DateTime? plannedBegin,
    DateTime? plannedEnd,
    int priority = 0,
  }) async {
    lastCreateError = null;
    try {
      final vals = await _values(
        name: name,
        description: description,
        projectId: projectId,
        stageId: stageId,
        assigneeIds: assigneeIds,
        partnerId: partnerId,
        allocatedHours: allocatedHours,
        underWarranty: underWarranty ? true : null,
        plannedBegin: plannedBegin,
        plannedEnd: plannedEnd,
        priority: priority,
      );

      // A draft slot is invisible to the people it is assigned to, so a
      // visit given to someone is published unless a status was chosen.
      vals['state'] ??= assigneeIds.isNotEmpty ? '2_published' : '1_draft';

      final id = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'create',
        'args': [vals],
        'kwargs': {},
      });
      return (id as num?)?.toInt();
    } catch (e) {
      lastCreateError = errorText(e);
      return null;
    }
  }

  /// Updates a visit. Returns null on success, or an error message.
  static Future<String?> updateSlot({
    required int id,
    String? name,
    String? description,
    int? projectId,
    int? stageId,
    List<int>? assigneeIds,
    int? partnerId,
    String? phone,
    double? allocatedHours,
    bool? underWarranty,
    DateTime? plannedBegin,
    DateTime? plannedEnd,
    int? priority,
  }) async {
    try {
      final vals = await _values(
        name: name,
        description: description,
        projectId: projectId,
        stageId: stageId,
        assigneeIds: assigneeIds,
        partnerId: partnerId,
        allocatedHours: allocatedHours,
        underWarranty: underWarranty,
        plannedBegin: plannedBegin,
        plannedEnd: plannedEnd,
        priority: priority,
      );

      // An emptied note has to clear it, not be skipped.
      if (!vals.containsKey('name') && name != null && description != null) {
        vals['name'] = false;
      }

      if (vals.isNotEmpty) {
        final ok = await OdooSessionManager.callKwWithCompany({
          'model': 'planning.slot',
          'method': 'write',
          'args': [
            [id],
            vals,
          ],
          'kwargs': {},
        });
        if (ok != true) return 'Failed to update the visit.';
      }

      // The customer's phone is the partner's, not the slot's. Best effort:
      // not every user may edit a contact.
      if (phone != null && partnerId != null) {
        try {
          await OdooSessionManager.callKwWithCompany({
            'model': 'res.partner',
            'method': 'write',
            'args': [
              [partnerId],
              {'phone': phone.isEmpty ? false : phone},
            ],
            'kwargs': {},
          });
        } catch (_) {}
      }
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  /// Deletes a visit. Returns null on success, or an error message.
  static Future<String?> deleteSlot(int id) async {
    try {
      final ok = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'unlink',
        'args': [
          [id],
        ],
        'kwargs': {},
      });
      return ok == true ? null : 'Failed to delete the visit.';
    } catch (e) {
      return errorText(e);
    }
  }

  // -------------------------------------------------------- timesheets

  /// Returns the timesheet lines linked to a visit, oldest first.
  ///
  /// Returns an empty list when the server has no link field or the request fails.
  static Future<List<Map<String, dynamic>>> slotTimesheets(int slotId) async {
    // No field to query by on this server -- see
    // [FsmGateway.hasAnalyticLineSlotLink] for why. Entries created here
    // still exist (folded into the global Timesheet list instead, with
    // the visit's name in their description), just not retrievable
    // per-visit without that field.
    if (!await FsmGateway.hasAnalyticLineSlotLink()) return [];
    try {
      final r = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'search_read',
        'args': [
          [
            ['planning_slot_id', '=', slotId],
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
      return r is List ? r.whereType<Map<String, dynamic>>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  /// Attaches a JPEG [bytes] to the visit (shows under its attachments and
  /// in the chatter). Returns null on success, or an error message.
  static Future<String?> uploadSlotPhoto({
    required int slotId,
    required Uint8List bytes,
    required String title,
  }) async {
    if (bytes.isEmpty) return 'The photo is empty. Please take it again.';

    // Name/mimetype from the real file signature, so Odoo can render the
    // thumbnail and preview (a wrong type shows only a placeholder icon).
    String ext = 'jpg';
    String mime = 'image/jpeg';
    if (bytes.length > 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      ext = 'png';
      mime = 'image/png';
    } else if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return 'The captured file is not a valid image. Please take it again.';
    }

    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .substring(0, 19)
          .replaceAll(':', '-')
          .replaceAll('T', '_');
      final attachmentId = await OdooSessionManager.callKwWithCompany({
        'model': 'ir.attachment',
        'method': 'create',
        'args': [
          {
            'name': '$title $stamp.$ext',
            'raw': base64Encode(bytes),
            'res_model': 'planning.slot',
            'res_id': slotId,
            'type': 'binary',
            'mimetype': mime,
          },
        ],
        'kwargs': {},
      });
      if (attachmentId is! num) return 'The photo could not be saved.';
      final id = attachmentId.toInt();

      // Read back what the server actually stored. If the file came out
      // empty, remove it and report the failure instead of leaving a
      // blank attachment behind.
      final stored = await OdooSessionManager.callKwWithCompany({
        'model': 'ir.attachment',
        'method': 'read',
        'args': [
          [id],
          ['file_size'],
        ],
        'kwargs': {},
      });
      final size = (stored is List && stored.isNotEmpty)
          ? (stored.first['file_size'] as num?)?.toInt() ?? 0
          : 0;
      if (size <= 0) {
        try {
          await OdooSessionManager.callKwWithCompany({
            'model': 'ir.attachment',
            'method': 'unlink',
            'args': [
              [id],
            ],
            'kwargs': {},
          });
        } catch (_) {}
        return 'The server stored an empty file. Please try again.';
      }

      // Best effort: also post it in the chatter so it's visible there.
      try {
        await OdooSessionManager.callKwWithCompany({
          'model': 'planning.slot',
          'method': 'message_post',
          'args': [
            [slotId],
          ],
          'kwargs': {
            'body': title,
            'attachment_ids': [id],
          },
        });
      } catch (_) {}
      return null;
    } catch (e) {
      return errorText(e);
    }
  }

  /// What Odoo logs a shift's time against (`planning.slot`
  /// `_get_timesheet_vals`): the shift's own project -- with
  /// `project_forecast` the shift has one, and Odoo's
  /// `_get_timesheetable_project` returns it -- and the shift's task, which
  /// `project_timesheet_forecast_field_service_sale` puts on the line. That
  /// task is what the Timesheet list shows (and groups by) for the line;
  /// leaving it off made every entry timed on a shift show no task.
  ///
  /// A shift with no project (or one without timesheets) falls back to the
  /// company's Field Service project, with no task.
  static Future<({int? projectId, int? taskId})> slotTimesheetTarget(
    int slotId,
  ) async {
    int? projectId;
    int? taskId;
    try {
      final available = await FsmGateway.slotFieldNames();
      final fields = [
        for (final f in const ['project_id', 'task_id'])
          if (available.contains(f)) f,
      ];
      if (fields.contains('project_id')) {
        final rows = await OdooSessionManager.callKwWithCompany({
          'model': 'planning.slot',
          'method': 'read',
          'args': [
            [slotId],
            fields,
          ],
          'kwargs': {},
        });
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          final row = rows.first as Map;
          final slotProject = refId(row['project_id']);
          if (slotProject != null &&
              await _projectAllowsTimesheets(slotProject)) {
            projectId = slotProject;
            taskId = refId(row['task_id']);
          }
        }
      }
    } catch (_) {
      // Unreadable shift: log on the Field Service project, as before.
    }
    return (projectId: projectId ?? await timesheetProjectId(), taskId: taskId);
  }

  /// The id of a many2one value (`[id, name]`), null when empty.
  static int? refId(dynamic ref) =>
      ref is List && ref.isNotEmpty && ref.first is num
      ? (ref.first as num).toInt()
      : null;

  /// Whether the project [projectId] has timesheets enabled; false when it cannot be read.
  static Future<bool> _projectAllowsTimesheets(int projectId) async {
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
      return rows is List &&
          rows.isNotEmpty &&
          rows.first is Map &&
          (rows.first as Map)['allow_timesheets'] == true;
    } catch (_) {
      return false;
    }
  }

  /// The line values that tie a timesheet entry to a shift: the shift
  /// itself (when the server has the field), its project and its task --
  /// see [slotTimesheetTarget]. Null when there is no project to log on.
  static Future<Map<String, dynamic>?> slotLineVals(int slotId) async {
    final target = await slotTimesheetTarget(slotId);
    final projectId = target.projectId;
    if (projectId == null) return null;
    final hasSlotLink = await FsmGateway.hasAnalyticLineSlotLink();
    return {
      if (hasSlotLink) 'planning_slot_id': slotId,
      'project_id': projectId,
      'task_id': ?target.taskId,
    };
  }

  /// Creates a timesheet line on a visit. Returns null on success, or an
  /// error message.
  static Future<String?> createSlotTimesheet({
    required int slotId,
    required String date,
    required String description,
    required double hours,
    int? employeeId,
  }) async {
    try {
      final link = await slotLineVals(slotId);
      if (link == null) {
        return 'Timesheets are not enabled for Field Service on this server '
            '(no Field Service project is set for the company).';
      }
      final hasSlotLink = link.containsKey('planning_slot_id');
      String name = description.isEmpty ? '/' : description;
      if (!hasSlotLink) {
        // No structural way to link this line back to the visit on this
        // server -- fold the visit's own name into the description
        // instead, so the entry is still identifiable in the timesheet
        // list.
        final visitName = await slotDisplayName(slotId);
        if (visitName != null) {
          name = description.isEmpty ? visitName : '$visitName: $description';
        }
      }
      final vals = <String, dynamic>{
        ...link,
        'date': date,
        'name': name,
        'unit_amount': hours,
      };
      if (employeeId != null) {
        vals['employee_id'] = employeeId;
      } else {
        // Self-logging (no employee override): set `user_id` explicitly
        // rather than leaving Odoo to derive it, matching what
        // `TimesheetService.logManual()`'s non-planning branch already
        // does. The global Timesheet list filters by
        // `['user_id', '=', userId]`, so an entry created here without it
        // would be created successfully but never actually show up there.
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null) vals['user_id'] = session.userId;
      }
      final id = await TimesheetLineWriter.create(vals);
      return id is num ? null : 'Failed to create timesheet entry.';
    } catch (e) {
      return errorText(e);
    }
  }

  /// The visit's own display text (first line of its note, same split
  /// [PlanningDomain.toTaskMap] uses), for folding into a timesheet
  /// description when there's no field to link the two records properly
  /// (see [FsmGateway.hasAnalyticLineSlotLink]).
  static Future<String?> slotDisplayName(int slotId) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'read',
        'args': [
          [slotId],
          ['name', 'display_name'],
        ],
        'kwargs': {},
      });
      if (rows is! List || rows.isEmpty) return null;
      final row = rows.first as Map;
      String text(dynamic v) =>
          (v is String) ? v.replaceAll('💬', '').trim() : '';
      final note = text(row['name']);
      final title = note.split('\n').first.trim();
      if (title.isNotEmpty) return title;
      final display = text(row['display_name']);
      return display.isNotEmpty ? display : null;
    } catch (_) {
      return null;
    }
  }
}
