import '../../../core/exceptions/odoo_error_mapper.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/planning_fsm_service.dart';
import '../model/shift_model.dart';

/// One page of the shift list.
class ShiftPage {
  /// Shifts on this page.
  final List<ShiftModel> shifts;
  /// Total number of shifts matching the query, across all pages.
  final int total;
  const ShiftPage(this.shifts, this.total);
}

/// A task offered by the shift form's Task picker (Odoo's "Search: Task").
class TaskChoice {
  /// Database id of the task.
  final int id;
  /// Task title.
  final String name;
  /// Project of the task, if any.
  final ShiftRef? project;
  /// Kanban stage of the task, if any.
  final ShiftRef? stage;
  /// Display names of the users assigned to the task.
  final List<String> assignees;
  /// Task priority (0 to 3 stars).
  final int priority;
  const TaskChoice({
    required this.id,
    required this.name,
    this.project,
    this.stage,
    this.assignees = const [],
    this.priority = 0,
  });

  /// What the picker hands back to the form.
  Map<String, dynamic> toResult() => {
    'id': id,
    'name': name,
    'project_id': project == null ? false : [project!.id, project!.name],
  };
}

/// The tasks for the picker, plus which stages Odoo shows folded and the
/// stage order (Odoo groups a task list in stage sequence).
class TaskChoices {
  /// The tasks offered by the picker.
  final List<TaskChoice> tasks;
  /// Ids of stages Odoo shows folded (collapsed by default).
  final Set<int> foldedStageIds;
  /// Maps stage id to its `sequence`, used to order the groups.
  final Map<int, int> stageSequence;
  const TaskChoices(
    this.tasks,
    this.foldedStageIds, [
    this.stageSequence = const {},
  ]);

  /// The tasks grouped by stage, groups in stage order ("No Stage" last).
  List<(ShiftRef?, List<TaskChoice>)> get byStage {
    final groups = <int, (ShiftRef?, List<TaskChoice>)>{};
    for (final t in tasks) {
      final key = t.stage?.id ?? -1;
      groups.putIfAbsent(key, () => (t.stage, <TaskChoice>[])).$2.add(t);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == -1) return 1;
        if (b == -1) return -1;
        final bySeq = (stageSequence[a] ?? 0).compareTo(stageSequence[b] ?? 0);
        return bySeq != 0 ? bySeq : a.compareTo(b);
      });
    return [for (final k in keys) groups[k]!];
  }
}

/// What the shift form saves.
class ShiftDraft {
  /// Ids of the assigned resources; written as a replace-all command.
  final List<int> resourceIds;
  /// Project id, or null for none.
  final int? projectId;
  /// Task id, or null for none.
  final int? taskId;
  /// Customer id, or null for none.
  final int? partnerId;

  /// Null leaves the customer's phone untouched.
  final String? phone;
  /// Start of the shift in local time.
  final DateTime start;
  /// End of the shift in local time.
  final DateTime end;

  /// Null lets Odoo compute it from the dates and the resource's calendar,
  /// as the web form does until the field is edited.
  final double? allocatedHours;
  /// Planning role id, or null for none.
  final int? roleId;
  /// Priority from 0 to 3 stars.
  final int priority;

  /// Null leaves it untouched.
  final bool? underWarranty;
  /// Internal note (the slot's `name`).
  final String note;

  const ShiftDraft({
    this.resourceIds = const [],
    this.projectId,
    this.taskId,
    this.partnerId,
    this.phone,
    required this.start,
    required this.end,
    this.allocatedHours,
    this.roleId,
    this.priority = 0,
    this.underWarranty,
    this.note = '',
  });

  /// The `planning.slot` values, limited to the fields this server has
  /// ([available]). A create leaves empty fields out; a write sends them
  /// as `false` so a cleared field really is cleared.
  Map<String, dynamic> toVals(Set<String> available, {required bool create}) {
    final vals = <String, dynamic>{
      'start_datetime': ShiftModel.toOdooUtc(start),
      'end_datetime': ShiftModel.toOdooUtc(end),
      'resource_ids': [
        [6, 0, resourceIds],
      ],
    };

    void many2one(String field, int? id) {
      if (!available.contains(field)) return;
      if (id != null && id > 0) {
        vals[field] = id;
      } else if (!create) {
        vals[field] = false;
      }
    }

    many2one('partner_id', partnerId);
    many2one('role_id', roleId);
    many2one('project_id', projectId);
    many2one('task_id', taskId);

    // Odoo refuses a task without its project; it fills the project in from
    // the task, but only when no project is sent at all.
    if (taskId != null &&
        taskId! > 0 &&
        vals['project_id'] == false &&
        available.contains('project_id')) {
      vals.remove('project_id');
    }

    if (allocatedHours != null && allocatedHours! >= 0) {
      vals['allocated_hours'] = allocatedHours;
    }
    if (available.contains('priority')) {
      vals['priority'] = priority.clamp(0, 3).toString();
    }
    if (underWarranty != null && available.contains('under_warranty')) {
      vals['under_warranty'] = underWarranty;
    }
    if (phone != null &&
        partnerId != null &&
        available.contains('partner_phone')) {
      vals['partner_phone'] = phone!.trim().isEmpty ? false : phone!.trim();
    }

    final text = note.trim();
    if (text.isNotEmpty) {
      vals['name'] = text;
    } else if (!create) {
      vals['name'] = false;
    }
    return vals;
  }
}

/// Odoo 20 shifts (`planning.slot`) for the Shift pages. Only used when
/// [FsmGateway.isPlanning] is true -- Odoo 17-19 never reach this class.
class ShiftService {
  /// The shift fields the pages use; anything this server lacks is dropped.
  static const List<String> wantedFields = [
    'id',
    'display_name',
    'name',
    'state',
    'start_datetime',
    'end_datetime',
    'allocated_hours',
    'break_time',
    'resource_ids',
    'user_ids',
    'role_id',
    'project_id',
    'task_id',
    'partner_id',
    'partner_phone',
    'priority',
    'sale_line_id',
    'under_warranty',
    'company_id',
    'intervention_effective_hours',
    'allow_timesheets',
    'show_sign_report',
    'worksheet_template_id',
    'worksheet_signed_by',
  ];

  /// Odoo's own order for shifts (`planning.slot._order`): by start date.
  /// The Start Timer list keeps it.
  static const String order = 'start_datetime desc, id desc';

  /// The Shift list's order: the shift created last comes first (`id` is the
  /// creation order and is unique, so pages never overlap or skip a shift).
  static const String newestFirst = 'id desc';

  /// The list domain: scheduled shifts only (what Odoo's Planning lists
  /// show), narrowed by "My Shifts" (Odoo's own filter: `user_ids = uid`),
  /// by state and by a search over the note, customer, role, resources,
  /// project and task.
  static List<dynamic> listDomain({
    required Set<String> available,
    String search = '',
    Set<ShiftState> states = const {},
    int? myUserId,
    bool withTask = false,
  }) {
    final domain = <dynamic>[...PlanningDomain.scheduledOnly];
    if (myUserId != null) domain.add(['user_ids', '=', myUserId]);
    // [withTask]: only shifts that have a task. A server without
    // `project_forecast` has no Task on a shift, so then there are none.
    if (withTask) {
      domain.add(
        available.contains('task_id')
            ? ['task_id', '!=', false]
            : ['id', '=', 0],
      );
    }
    if (states.isNotEmpty) {
      domain.add([
        'state',
        'in',
        [for (final s in ShiftState.values) if (states.contains(s)) s.code],
      ]);
    }
    final q = search.trim();
    if (q.isNotEmpty) {
      final fields = [
        for (final f in const [
          'name',
          'partner_id',
          'role_id',
          'resource_ids',
          'project_id',
          'task_id',
        ])
          if (available.contains(f)) f,
      ];
      if (fields.isNotEmpty) {
        domain.addAll(List.filled(fields.length - 1, '|'));
        for (final f in fields) {
          domain.add([f, 'ilike', q]);
        }
      }
    }
    return domain;
  }

  /// Returns the names of the fields `planning.slot` has on this server, as
  /// reported by [FsmGateway.slotFieldNames].
  Future<Set<String>> availableFields() => FsmGateway.slotFieldNames();

  /// Returns [wantedFields] limited to those this server actually has.
  Future<List<String>> _readFields() async {
    final available = await availableFields();
    return [for (final f in wantedFields) if (available.contains(f)) f];
  }

  /// Runs a shift read; when Odoo refuses it because a shift field the app
  /// thought was there isn't (any more) -- a module removed, or a list read
  /// for another database -- the field list is read again and the read is
  /// tried once more with only the fields this database really has.
  static Future<T> withFreshSlotFields<T>(Future<T> Function() read) async {
    try {
      return await read();
    } catch (e) {
      if (OdooErrorMapper.invalidField(e)?.model != 'planning.slot') rethrow;
      FsmGateway.forgetSlotFields();
      return read();
    }
  }

  /// Loads one page of shifts together with the total match count.
  ///
  /// Filters by [search] text, [states] and [mine] (only the current user's
  /// shifts); [withTask] keeps only shifts that have a task, and [sortBy] is an
  /// Odoo order string. Retries once with a refreshed field list if the server
  /// rejects a field.
  Future<ShiftPage> fetchShifts({
    String search = '',
    Set<ShiftState> states = const {},
    bool mine = false,
    int offset = 0,
    int limit = 20,
    bool withTask = false,
    String sortBy = newestFirst,
  }) => withFreshSlotFields(
    () => _fetchShifts(
      search: search,
      states: states,
      mine: mine,
      offset: offset,
      limit: limit,
      withTask: withTask,
      sortBy: sortBy,
    ),
  );

  /// Runs the count and the paged `search_read` in parallel, then resolves the
  /// resource names of the returned shifts.
  Future<ShiftPage> _fetchShifts({
    String search = '',
    Set<ShiftState> states = const {},
    bool mine = false,
    int offset = 0,
    int limit = 20,
    bool withTask = false,
    String sortBy = newestFirst,
  }) async {
    final available = await availableFields();
    int? userId;
    if (mine) userId = (await OdooSessionManager.getCurrentSession())?.userId;
    final domain = listDomain(
      available: available,
      search: search,
      states: states,
      myUserId: userId,
      withTask: withTask,
    );
    final results = await Future.wait([
      OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'search_count',
        'args': [domain],
        'kwargs': {},
      }),
      OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': await _readFields(),
          'order': sortBy,
          'limit': limit,
          'offset': offset,
        },
      }),
    ]);
    final total = (results[0] as num?)?.toInt() ?? 0;
    final rows = results[1] is List
        ? (results[1] as List).whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    final names = await _resourceNames([
      for (final r in rows)
        if (r['resource_ids'] is List)
          ...(r['resource_ids'] as List).whereType<num>().map((e) => e.toInt()),
    ]);
    return ShiftPage([
      for (final r in rows) ShiftModel.fromMap(r, resourceNames: names),
    ], total);
  }

  /// One shift, with its customer's address. Null if it no longer exists.
  Future<ShiftModel?> fetchShift(int id) =>
      withFreshSlotFields(() => _fetchShift(id));

  /// Reads one shift with the available fields, resolving its resource names and
  /// its customer's address; null when no row is found.
  Future<ShiftModel?> _fetchShift(int id) async {
    final rows = await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'search_read',
      'args': [
        [
          ['id', '=', id],
        ],
      ],
      'kwargs': {'fields': await _readFields(), 'limit': 1},
    });
    if (rows is! List || rows.isEmpty) return null;
    final row = Map<String, dynamic>.from(rows.first as Map);
    final names = await _resourceNames([
      if (row['resource_ids'] is List)
        ...(row['resource_ids'] as List).whereType<num>().map((e) => e.toInt()),
    ]);
    final partner = ShiftRef.from(row['partner_id']);
    final address = partner == null ? '' : await _partnerAddress(partner.id);
    return ShiftModel.fromMap(
      row,
      resourceNames: names,
      partnerAddress: address,
    );
  }

  /// Looks up name and kind (person or equipment) of the resources [ids],
  /// including archived ones. Returns an empty map when the lookup fails.
  Future<Map<int, ShiftResource>> _resourceNames(List<int> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'resource.resource',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids.toSet().toList()],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name', 'resource_type'],
          'context': {'active_test': false},
        },
      });
      return {
        if (rows is List)
          for (final r in rows.whereType<Map<String, dynamic>>())
            (r['id'] as num).toInt(): ShiftResource(
              (r['id'] as num).toInt(),
              r['name']?.toString() ?? '',
              isMaterial: r['resource_type'] == 'material',
            ),
      };
    } catch (_) {
      return {};
    }
  }

  /// Builds a multi-line address (street, city and zip, country) for a customer.
  /// Returns an empty string when there is none or the lookup fails.
  Future<String> _partnerAddress(int partnerId) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'res.partner',
        'method': 'read',
        'args': [
          [partnerId],
          ['street', 'street2', 'city', 'zip', 'country_id'],
        ],
        'kwargs': {},
      });
      if (rows is! List || rows.isEmpty) return '';
      final p = rows.first as Map;
      String s(dynamic v) => v is String ? v.trim() : '';
      final country = p['country_id'] is List
          ? (p['country_id'] as List)[1].toString()
          : '';
      return [
        [s(p['street']), s(p['street2'])].where((e) => e.isNotEmpty).join(', '),
        [s(p['city']), s(p['zip'])].where((e) => e.isNotEmpty).join(' '),
        country,
      ].where((e) => e.isNotEmpty).join('\n');
    } catch (_) {
      return '';
    }
  }

  // ------------------------------------------------------------- writes

  /// Creates a shift; returns its id. Throws with the server's message.
  Future<int> createShift(ShiftDraft draft) async {
    final available = await availableFields();
    try {
      final id = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'create',
        'args': [draft.toVals(available, create: true)],
        'kwargs': {},
      });
      return (id as num).toInt();
    } catch (e) {
      throw Exception(PlanningFsmService.errorText(e));
    }
  }

  /// Saves the form on an existing shift. Returns an error message, or null.
  Future<String?> updateShift(int id, ShiftDraft draft) async {
    final available = await availableFields();
    try {
      final ok = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'write',
        'args': [
          [id],
          draft.toVals(available, create: false),
        ],
        'kwargs': {},
      });
      return ok == true ? null : 'Failed to save the shift.';
    } catch (e) {
      return PlanningFsmService.errorText(e);
    }
  }

  /// Odoo's Publish button (`action_send`): the shift becomes Scheduled and
  /// its people are notified. Returns an error message, or null.
  Future<String?> publish(int id) => _notifyingAction(id, 'action_send');

  /// Back to Draft (`action_unpublish`, Planning managers only).
  Future<String?> resetToDraft(int id) =>
      _notifyingAction(id, 'action_unpublish');

  /// These actions answer with a notification; a "danger"/"warning" one is
  /// the server saying no.
  Future<String?> _notifyingAction(int id, String method) async {
    try {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': method,
        'args': [
          [id],
        ],
        'kwargs': {},
      });
      return notificationError(result);
    } catch (e) {
      return PlanningFsmService.errorText(e);
    }
  }

  /// The message of a failed display_notification action, or null.
  static String? notificationError(dynamic result) {
    if (result is! Map) return null;
    final params = result['params'];
    if (params is! Map) return null;
    final type = params['type']?.toString();
    if (type != 'danger' && type != 'warning') return null;
    final message = params['message']?.toString().trim() ?? '';
    final title = params['title']?.toString().trim() ?? '';
    return message.isNotEmpty
        ? message
        : (title.isNotEmpty ? title : 'The server refused this action.');
  }

  // ------------------------------------------------------------ lookups

  /// Resources (people and equipment) for the Resources field.
  Future<List<Map<String, dynamic>>> fetchResources() async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'resource.resource',
        'method': 'search_read',
        'args': [[]],
        'kwargs': {
          'fields': ['id', 'name', 'resource_type'],
          'order': 'name asc',
          'limit': 500,
        },
      });
      return rows is List ? rows.whereType<Map<String, dynamic>>().toList() : [];
    } catch (_) {
      return [];
    }
  }

  /// Returns the planning roles for the Role field.
  Future<List<Map<String, dynamic>>> fetchRoles() => PlanningFsmService.roles();

  /// The Project field: the Field Service project only, pre-selected (see
  /// [PlanningFsmService.projectOptions]).
  Future<ProjectOptions> fetchProjectOptions() =>
      PlanningFsmService.projectOptions();

  /// Per instance (each page has its own service), so switching to another
  /// server never reuses an old answer.
  Set<String>? _taskFields;

  /// Returns the field names of `project.task` on this server, cached per
  /// instance.
  ///
  /// Falls back to a small known set (not cached) if the lookup fails, so the
  /// picker still works.
  Future<Set<String>> _projectTaskFields() async {
    final known = _taskFields;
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
        return _taskFields = {for (final k in info.keys) k.toString()};
      }
    } catch (_) {}
    return const {'id', 'name', 'project_id', 'stage_id', 'user_ids'};
  }

  /// Odoo's domain for a shift's Task field: the project's tasks (every
  /// task when no project is chosen yet), never templates.
  static List<dynamic> taskDomain({
    int? projectId,
    String search = '',
    bool hasTemplates = true,
  }) => [
    if (projectId != null) ['project_id', '=', projectId],
    if (hasTemplates) ['is_template', '=', false],
    if (search.trim().isNotEmpty) ['name', 'ilike', search.trim()],
  ];

  /// The tasks the Task picker lists (Odoo's "Search: Task" dialog), in
  /// Odoo's own task order, with assignee names and folded stages.
  Future<TaskChoices> fetchTaskChoices({
    int? projectId,
    String search = '',
  }) async {
    final fields = await _projectTaskFields();
    final rows = await OdooSessionManager.callKwWithCompany({
      'model': 'project.task',
      'method': 'search_read',
      'args': [
        taskDomain(
          projectId: projectId,
          search: search,
          hasTemplates: fields.contains('is_template'),
        ),
      ],
      'kwargs': {
        'fields': [
          for (final f in const [
            'id',
            'name',
            'project_id',
            'stage_id',
            'user_ids',
            'priority',
          ])
            if (fields.contains(f)) f,
        ],
        'limit': 300,
      },
    });
    final list = rows is List
        ? rows.whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];

    final userIds = <int>{
      for (final r in list)
        if (r['user_ids'] is List)
          ...(r['user_ids'] as List).whereType<num>().map((e) => e.toInt()),
    };
    final stageIds = <int>{
      for (final r in list)
        if (ShiftRef.from(r['stage_id']) != null)
          ShiftRef.from(r['stage_id'])!.id,
    };
    final lookups = await Future.wait([
      _names('res.users', userIds),
      _stageInfo(stageIds),
    ]);
    final userNames = lookups[0] as Map<int, String>;
    final stages = lookups[1] as Map<int, (bool, int)>;

    return TaskChoices([
      for (final r in list)
        TaskChoice(
          id: (r['id'] as num).toInt(),
          name: r['name']?.toString() ?? '',
          project: ShiftRef.from(r['project_id']),
          stage: ShiftRef.from(r['stage_id']),
          assignees: [
            if (r['user_ids'] is List)
              for (final u in (r['user_ids'] as List).whereType<num>())
                if (userNames[u.toInt()] != null) userNames[u.toInt()]!,
          ],
          priority: int.tryParse(r['priority']?.toString() ?? '') ?? 0,
        ),
    ], {
      for (final e in stages.entries)
        if (e.value.$1) e.key,
    }, {
      for (final e in stages.entries) e.key: e.value.$2,
    });
  }

  /// Returns an id to name map for the records [ids] of [model], including
  /// archived ones. Returns an empty map when the lookup fails.
  Future<Map<int, String>> _names(String model, Set<int> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': model,
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids.toList()],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'name'],
          'context': {'active_test': false},
        },
      });
      return {
        if (rows is List)
          for (final r in rows.whereType<Map<String, dynamic>>())
            (r['id'] as num).toInt(): r['name']?.toString() ?? '',
      };
    } catch (_) {
      return {};
    }
  }

  /// Stage id -> (folded, sequence).
  Future<Map<int, (bool, int)>> _stageInfo(Set<int> ids) async {
    if (ids.isEmpty) return {};
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task.type',
        'method': 'search_read',
        'args': [
          [
            ['id', 'in', ids.toList()],
          ],
        ],
        'kwargs': {
          'fields': ['id', 'fold', 'sequence'],
        },
      });
      return {
        if (rows is List)
          for (final r in rows.whereType<Map<String, dynamic>>())
            (r['id'] as num).toInt(): (
              r['fold'] == true,
              (r['sequence'] as num?)?.toInt() ?? 0,
            ),
      };
    } catch (_) {
      return {};
    }
  }

  /// The resources of a task's assignees -- what Odoo puts in an empty
  /// Resources field when a task is picked (`task.user_ids.employee_id.
  /// resource_id`).
  Future<List<int>> taskAssigneeResources(int taskId) async {
    try {
      final tasks = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'read',
        'args': [
          [taskId],
          ['user_ids'],
        ],
        'kwargs': {},
      });
      if (tasks is! List || tasks.isEmpty) return [];
      final users = (tasks.first as Map)['user_ids'];
      if (users is! List || users.isEmpty) return [];
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'resource.resource',
        'method': 'search_read',
        'args': [
          [
            ['user_id', 'in', users.whereType<num>().toList()],
            ['resource_type', '=', 'user'],
          ],
        ],
        'kwargs': {
          'fields': ['id'],
        },
      });
      return [
        if (rows is List)
          for (final r in rows.whereType<Map<String, dynamic>>())
            (r['id'] as num).toInt(),
      ];
    } catch (_) {
      return [];
    }
  }
}
