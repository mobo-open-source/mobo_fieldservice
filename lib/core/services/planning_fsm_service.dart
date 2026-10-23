import 'dart:convert';
import 'dart:typed_data';

import 'package:odoo_rpc/odoo_rpc.dart';

import 'fsm_gateway.dart';
import 'odoo_session_manager.dart';

/// Writes and lookups for Field Service on Odoo 20, where a visit is a
/// `planning.slot` (see [FsmGateway]). The task screens keep calling the
/// same `TaskService` / `TimesheetService` methods; on Odoo 20 those hand
/// over to this class.
///
/// Mapping used throughout (task screen -> slot):
///   * project  -> `role_id` (Planning role)
///   * stage    -> `state` (New/Planned/In Progress/Done)
///   * title + description -> the slot's note (`name`): first line is the
///     title, the rest the description
///   * assignees (users) -> `resource_ids` (their Planning resources)
///   * deadline -> `end_datetime`, planned start -> `start_datetime`
///   * timesheets -> `account.analytic.line` with `planning_slot_id`, on the
///     company's Field Service project
class PlanningFsmService {
  const PlanningFsmService._();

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

  /// Planning roles — the Odoo 20 counterpart of the "project" dropdown.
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

  static int? _timesheetProject;

  /// The project timesheets are booked on.
  ///
  /// Tries the company's own Field Service project (`planning_project_id`)
  /// first -- that field only exists when the Field-Service/Sale/Timesheet
  /// bridge module is installed (it needs Sales linked in specifically for
  /// invoicing), and the `read` below throws "Invalid field" on any server
  /// that doesn't have it, which the surrounding try/catch used to treat
  /// identically to "genuinely not configured". A server can easily have
  /// Timesheets and Planning installed without that specific bridge, so
  /// this falls back to any project with timesheets enabled at all -- the
  /// only thing an analytic line on a planning slot actually needs.
  static Future<int?> timesheetProjectId() async {
    if (_timesheetProject != null) return _timesheetProject;
    try {
      final me = await OdooSessionManager.getCurrentSession();
      final users = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'read',
        'args': [
          [me?.userId],
          ['company_id'],
        ],
        'kwargs': {},
      });
      final company = (users is List && users.isNotEmpty)
          ? users.first['company_id']
          : null;
      final companyId = company is List ? company.first : null;

      try {
        final rows = await OdooSessionManager.callKwWithCompany({
          'model': 'res.company',
          'method': 'read',
          'args': [
            [companyId],
            ['planning_project_id'],
          ],
          'kwargs': {},
        });
        final p = (rows is List && rows.isNotEmpty)
            ? rows.first['planning_project_id']
            : null;
        if (p is List && p.isNotEmpty) {
          return _timesheetProject = (p.first as num).toInt();
        }
      } catch (_) {
        /// `planning_project_id` doesn't exist on this server at all --
        /// fall through to the generic lookup below instead of giving up.
      }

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
        return _timesheetProject =
            (projects.first['id'] as num).toInt();
      }
    } catch (_) {}
    return null;
  }

  static void reset() => _timesheetProject = null;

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

  static Future<Map<String, dynamic>> _values({
    String? name,
    String? description,
    int? roleId,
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
    if (roleId != null && roleId > 0) vals['role_id'] = roleId;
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
    required int roleId,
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
        roleId: roleId,
        stageId: stageId,
        assigneeIds: assigneeIds,
        partnerId: partnerId,
        allocatedHours: allocatedHours,
        underWarranty: underWarranty ? true : null,
        plannedBegin: plannedBegin,
        plannedEnd: plannedEnd,
        priority: priority,
      );

      /// A draft slot is invisible to the people it is assigned to, so a
      /// visit given to someone is published unless a status was chosen.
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
    int? roleId,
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
        roleId: roleId,
        stageId: stageId,
        assigneeIds: assigneeIds,
        partnerId: partnerId,
        allocatedHours: allocatedHours,
        underWarranty: underWarranty,
        plannedBegin: plannedBegin,
        plannedEnd: plannedEnd,
        priority: priority,
      );

      /// An emptied note has to clear it, not be skipped.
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

      /// The customer's phone is the partner's, not the slot's. Best effort:
      /// not every user may edit a contact.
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

  static Future<List<Map<String, dynamic>>> slotTimesheets(int slotId) async {
    /// No field to query by on this server -- see
    /// [FsmGateway.hasAnalyticLineSlotLink] for why. Entries created here
    /// still exist (folded into the global Timesheet list instead, with
    /// the visit's name in their description), just not retrievable
    /// per-visit without that field.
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

    /// Name/mimetype from the real file signature, so Odoo can render the
    /// thumbnail and preview (a wrong type shows only a placeholder icon).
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

      /// Read back what the server actually stored. If the file came out
      /// empty, remove it and report the failure instead of leaving a
      /// blank attachment behind.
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

      /// Best effort: also post it in the chatter so it's visible there.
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
      final project = await timesheetProjectId();
      if (project == null) {
        return 'Timesheets are not enabled for Field Service on this server '
            '(no Field Service project is set for the company).';
      }
      final hasSlotLink = await FsmGateway.hasAnalyticLineSlotLink();
      String name = description.isEmpty ? '/' : description;
      if (!hasSlotLink) {
        /// No structural way to link this line back to the visit on this
        /// server -- fold the visit's own name into the description
        /// instead, so the entry is still identifiable in the timesheet
        /// list.
        final visitName = await slotDisplayName(slotId);
        if (visitName != null) {
          name = description.isEmpty ? visitName : '$visitName: $description';
        }
      }
      final vals = <String, dynamic>{
        if (hasSlotLink) 'planning_slot_id': slotId,
        'project_id': project,
        'date': date,
        'name': name,
        'unit_amount': hours,
      };
      if (employeeId != null) {
        vals['employee_id'] = employeeId;
      } else {
        /// Self-logging (no employee override): set `user_id` explicitly
        /// rather than leaving Odoo to derive it, matching what
        /// `TimesheetService.logManual()`'s non-planning branch already
        /// does. The global Timesheet list filters by
        /// `['user_id', '=', userId]`, so an entry created here without it
        /// would be created successfully but never actually show up there.
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null) vals['user_id'] = session.userId;
      }
      final id = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'create',
        'args': [vals],
        'kwargs': {},
      });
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
