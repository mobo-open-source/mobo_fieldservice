import 'odoo_session_manager.dart';
import 'planning_fsm_service.dart';

/// One door to "field service tasks", whichever Odoo series is connected.
///
/// * **Odoo 17-19** — Field Service lives on `project.task` (`is_fsm`, from
///   the `industry_fsm` module). Calls go straight to that model, unchanged.
/// * **Odoo 20** — `industry_fsm` no longer exists. Field Service was rebuilt
///   on Planning (`planning_field_service`): a visit is a `planning.slot`
///   with a customer (`partner_id`) and a state, not a task with a stage.
///   Reads are translated onto `planning.slot` and the rows are reshaped to
///   look like `project.task` rows, so the task screens, models and parsers
///   keep working without knowing which backend they are talking to.
///
/// Feature parity with Odoo 20's own Planning/Field Service workflow: list,
/// detail, stats, Start/Complete, customer signature, materials, the
/// Properties-field worksheet, and the intervention PDF report. Anything
/// that genuinely has no Odoo 20 counterpart (subtasks, tags, archive) is
/// reported through [unsupportedMessage] or simply hidden instead of
/// failing against a model/field that isn't there.
class FsmGateway {
  const FsmGateway._();

  static const String unsupportedMessage =
      'This is not available on Odoo 20 yet.';

  static bool? _planning;

  /// Synchronous view of [isPlanning] for widgets that can't await. Only
  /// true once detection has completed (any task fetch does this first).
  static bool get isPlanningCached => _planning == true;
  static Set<String>? _slotFieldNames;
  static bool? _hasAnalyticLineSlotLink;
  static bool? _hasSaleLinePlanningSlotLink;

  /// Forget the detection — call on logout / account switch, like the other
  /// per-server caches in [OdooSessionManager].
  static void reset() {
    _isPlanningManagerCache = null;
    _planning = null;
    _slotFieldNames = null;
    _hasAnalyticLineSlotLink = null;
    _hasSaleLinePlanningSlotLink = null;
  }

  static bool? _isPlanningManagerCache;

  /// Whether the signed-in user is a Planning manager. Odoo shows billing
  /// switches such as Under Warranty only to them. A definite answer is
  /// cached; if the check itself fails the answer is "no" (not cached), so a
  /// billing-affecting option is never exposed by mistake.
  static Future<bool> isPlanningManager() async {
    final known = _isPlanningManagerCache;
    if (known != null) return known;
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return false;
      // has_group takes (uid, xmlid) from Odoo 18, just (xmlid) before.
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'has_group',
        'args': [session.userId, 'planning.group_planning_manager'],
        'kwargs': {},
      });
      if (result is bool) return _isPlanningManagerCache = result;
    } catch (_) {}
    return false;
  }

  /// Whether `account.analytic.line.planning_slot_id` exists on this
  /// server -- only true when the Field-Service/Sale/Timesheet bridge
  /// module (`planning_field_service_sale_timesheet`) is installed. A
  /// server can easily have Planning, Field Service and Timesheets all
  /// installed without that specific bridge (it also needs Sales linked
  /// in for invoicing), in which case this field plainly doesn't exist --
  /// every read/write that names it fails with "Invalid field" rather
  /// than a normal empty result, so callers need to know up front rather
  /// than from a crash.
  static Future<bool> hasAnalyticLineSlotLink() async {
    final known = _hasAnalyticLineSlotLink;
    if (known != null) return known;
    try {
      final info = await OdooSessionManager.callKwWithCompany({
        'model': 'account.analytic.line',
        'method': 'fields_get',
        'args': [
          ['planning_slot_id'],
        ],
        'kwargs': {
          'attributes': ['type'],
        },
      });
      return _hasAnalyticLineSlotLink =
          info is Map && info.containsKey('planning_slot_id');
    } catch (_) {
      return _hasAnalyticLineSlotLink = false;
    }
  }

  /// Whether `sale.order.line.planning_slot_id` exists on this server --
  /// the field Odoo 20's own materials/products view
  /// (`action_view_material`) uses to link a sale order line back to a
  /// visit. Only present once Sales is wired in on top of Field Service
  /// (base `sale_planning`, or the Field-Service/Sale/Timesheet bridge).
  /// Same cached-capability shape as [hasAnalyticLineSlotLink]: a positive
  /// result is cached forever, a negative one isn't, so a later module
  /// install is picked up without a logout.
  static Future<bool> hasSaleLinePlanningSlotLink() async {
    final known = _hasSaleLinePlanningSlotLink;
    if (known != null) return known;
    try {
      final info = await OdooSessionManager.callKwWithCompany({
        'model': 'sale.order.line',
        'method': 'fields_get',
        'args': [
          ['planning_slot_id'],
        ],
        'kwargs': {
          'attributes': ['type'],
        },
      });
      final has = info is Map && info.containsKey('planning_slot_id');
      if (has) _hasSaleLinePlanningSlotLink = true;
      return has;
    } catch (_) {
      return false;
    }
  }

  /// The `planning.slot` fields this database really has. Several of the
  /// ones the task screens want (`intervention_effective_hours`,
  /// `under_warranty`, ...) come from optional add-on modules, and Odoo
  /// fails a whole read on a single unknown field name.
  static Future<Set<String>> slotFieldNames() async {
    final known = _slotFieldNames;
    if (known != null) return known;
    try {
      final info = await OdooSessionManager.callKwWithCompany({
        'model': 'planning.slot',
        'method': 'fields_get',
        'args': [],
        'kwargs': {
          'attributes': ['type'],
        },
      });
      if (info is Map && info.isNotEmpty) {
        return _slotFieldNames = {for (final k in info.keys) k.toString()};
      }
    } catch (_) {}

    /// Unknown: fall back to the fields every Planning install has.
    return PlanningDomain.coreFields.toSet();
  }

  /// True when the connected server has Planning-based Field Service
  /// (Odoo 20) and no `industry_fsm`.
  static Future<bool> isPlanning() async {
    final known = _planning;
    if (known != null) return known;
    try {
      final rows = await OdooSessionManager.safeCallKwWithoutCompany({
        'model': 'ir.module.module',
        'method': 'search_read',
        'args': [
          [
            [
              'name',
              'in',
              ['industry_fsm', 'planning_field_service'],
            ],
            [
              'state',
              'in',
              ['installed', 'to upgrade'],
            ],
          ],
        ],
        'kwargs': {
          'fields': ['name'],
        },
      });
      final names = <String>{
        if (rows is List)
          for (final r in rows)
            if (r is Map) r['name'].toString(),
      };
      _planning =
          !names.contains('industry_fsm') &&
          names.contains('planning_field_service');
    } catch (_) {
      /// Couldn't tell — assume the classic backend and retry next time.
      return false;
    }
    return _planning!;
  }

  // ---------------------------------------------------------------- reads

  /// `search_read` over field-service tasks. [fields] and [order] describe
  /// `project.task`; on Odoo 20 they are ignored in favour of the slot
  /// equivalents (a slot has no name to sort by, so newest first).
  static Future<List<Map<String, dynamic>>> searchTasks(
    List<dynamic> domain, {
    required List<String> fields,
    String? order,
    int? limit,
    int? offset,
  }) async {
    if (!await isPlanning()) {
      final result = await OdooSessionManager.callKwWithCompany({
        'model': 'project.task',
        'method': 'search_read',
        'args': [domain],
        'kwargs': {
          'fields': fields,
          'order': ?order,
          'limit': ?limit,
          'offset': ?offset,
        },
      });
      final rows = result is List
          ? result.whereType<Map<String, dynamic>>().toList()
          : <Map<String, dynamic>>[];
      for (final row in rows) {
        // ignore: avoid_print
        print(
          'FsmGateway.searchTasks (project.task) raw: '
          'id=${row['id']} name=${row['name']}',
        );
      }
      return rows;
    }

    final available = await slotFieldNames();
    final result = await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'search_read',
      'args': [PlanningDomain.translate(domain, available)],
      'kwargs': {
        'fields': PlanningDomain.slotFields.where(available.contains).toList(),
        'order': 'start_datetime desc, id desc',
        'limit': ?limit,
        'offset': ?offset,
      },
    });
    if (result is! List) return [];
    final rawRows = result.whereType<Map<String, dynamic>>().toList();
    for (final row in rawRows) {
      // ignore: avoid_print
      print(
        'FsmGateway.searchTasks (planning.slot) raw: '
        'id=${row['id']} name=${row['name']}',
      );
    }
    final allowMaterial = await hasSaleLinePlanningSlotLink();
    return rawRows
        .map(
          (row) => PlanningDomain.toTaskMap(row, allowMaterial: allowMaterial),
        )
        .toList();
  }

  static Future<int> countTasks(List<dynamic> domain) async {
    final planning = await isPlanning();
    final available = planning ? await slotFieldNames() : const <String>{};
    final result = await OdooSessionManager.callKwWithCompany({
      'model': planning ? 'planning.slot' : 'project.task',
      'method': 'search_count',
      'args': [planning ? PlanningDomain.translate(domain, available) : domain],
      'kwargs': {},
    });
    return (result as num?)?.toInt() ?? 0;
  }

  // -------------------------------------------------------------- actions

  /// Starts one visit (draft/published -> in_progress) -- Odoo 20's own
  /// status-bar "Start" button, `action_sign_in`. Auto-assigns the current
  /// user if the visit is unassigned and stamps `start_datetime`, same as
  /// the web client. Returns an error message, or null on success.
  static Future<String?> startTask(int id) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'action_sign_in',
      'args': [
        [id],
      ],
      'kwargs': {},
    });
    return null;
  }

  /// Marks one visit as done. Returns an error message, or null on success.
  static Future<String?> completeTask(int id) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'action_complete',
      'args': [
        [id],
      ],
      'kwargs': {},
    });
    return null;
  }

  /// Saves a customer signature directly on the visit -- Odoo 20 stores it
  /// as a `Binary`/`Char` pair on `planning.slot` itself
  /// (`worksheet_signature`/`worksheet_signed_by`), unlike 17-19's
  /// portal-webview signing flow. Returns an error message, or null on
  /// success.
  static Future<String?> signVisit(
    int id, {
    required String base64Png,
    required String signedBy,
  }) async {
    await OdooSessionManager.callKwWithCompany({
      'model': 'planning.slot',
      'method': 'write',
      'args': [
        [id],
        {'worksheet_signature': base64Png, 'worksheet_signed_by': signedBy},
      ],
      'kwargs': {},
    });
    return null;
  }
}

/// Translation between the app's `project.task` vocabulary and
/// `planning.slot` (Odoo 20).
class PlanningDomain {
  const PlanningDomain._();

  /// Fields every Planning install has (no optional add-on needed).
  static const List<String> coreFields = [
    'id',
    'name',
    'display_name',
    'role_id',
    'state',
    'user_ids',
    'partner_id',
    'start_datetime',
    'end_datetime',
    'priority',
    'allocated_hours',
    'company_id',
    'create_date',
    'write_date',
    'sequence',
  ];

  static const List<String> slotFields = [
    'id',
    'name',
    'display_name',
    'role_id',
    'state',
    'user_ids',
    'partner_id',
    'start_datetime',
    'end_datetime',
    'priority',
    'allocated_hours',
    'intervention_effective_hours',
    'under_warranty',
    'allow_timesheets',
    'company_id',
    'create_date',
    'write_date',
    'sequence',

    /// Core `planning_field_service` fields (every Field Service install
    /// has them), used to drive the Sign Report button and the read-only
    /// travel-time info row. Filtered against [slotFieldNames] like every
    /// other optional field above, so a server without them just omits the
    /// read instead of failing it.
    'show_sign_report',
    'worksheet_signed_by',
    'worksheet_template_id',
    'travel_time_in',
    'travel_time_out',
    'travel_distance_in',
    'travel_distance_out',

    /// Only present with Sales wired in (base `sale_planning`, or the
    /// Field-Service/Sale/Timesheet bridge) -- the sale order materials
    /// are read from.
    'sale_order_id',
  ];

  /// Matches no record / every record. Used for task-only conditions, so a
  /// domain keeps its exact `|` / `&` / `!` structure when a leaf is dropped.
  static const List<dynamic> _never = ['id', '=', 0];
  static const List<dynamic> _always = ['id', '>', 0];

  static const Map<String, String> stateByStageWord = {
    'new': '1_draft',
    'draft': '1_draft',
    'plan': '2_published',
    'sched': '2_published',
    'progress': '3_in_progress',
    'ongoing': '3_in_progress',
    'done': '4_completed',
    'complete': '4_completed',
  };

  static const Map<String, String> stageLabelByState = {
    '1_draft': 'New',
    '2_published': 'Planned',
    '3_in_progress': 'In Progress',
    '4_completed': 'Done',
  };

  /// Every visit needs a customer: that is exactly the domain Odoo's own
  /// Field Service menu uses to separate its slots from plain shifts.
  static const List<dynamic> baseDomain = [
    ['partner_id', '!=', false],
  ];

  /// Translate a `project.task` domain into a `planning.slot` one.
  static List<dynamic> translate(
    List<dynamic> domain, [
    Set<String> available = const {},
  ]) {
    final out = <dynamic>[...baseDomain];
    final translated = <dynamic>[];
    for (final token in domain) {
      if (token is String) {
        translated.add(token);
      } else if (token is List && token.length == 3) {
        translated.addAll(_leaf(token, available));
      }
    }
    if (translated.isNotEmpty) {
      /// Prefix notation ANDs top-level terms implicitly, so appending is
      /// enough.
      out.addAll(translated);
    }
    return out;
  }

  static Set<String> _statesFor(dynamic value) {
    final words = (value is List ? value : [value]).map(
      (v) => v.toString().toLowerCase(),
    );
    final states = <String>{};
    for (final w in words) {
      stateByStageWord.forEach((key, state) {
        if (w.contains(key)) states.add(state);
      });
    }
    return states;
  }

  static List<dynamic> _stateLeaf(Set<String> states) =>
      states.isEmpty ? _never : ['state', 'in', states.toList()];

  static List<dynamic> _leaf(List<dynamic> leaf, Set<String> available) {
    final field = leaf[0].toString();
    final op = leaf[1].toString();
    final value = leaf[2];

    switch (field) {
      /// Task-only structure with no slot equivalent: always satisfied.
      case 'is_fsm':
      case 'project_id':
      case 'has_template_ancestor':
      case 'has_project_template':
      case 'display_in_project':
      case 'parent_id':
      case 'task_id.is_fsm':
        return [_always];

      /// Slots can't be archived.
      case 'active':
        return [(op == '=' && value == false) ? _never : _always];

      case 'stage_id.name':
        if (op == 'ilike' || op == '=' || op == 'in' || op == '=ilike') {
          return [_stateLeaf(_statesFor(value))];
        }
        return [_always];

      case 'stage_id':
        if (op == 'in' || op == '=') {
          final ids = value is List ? value : [value];
          final states = <String>{
            for (final id in ids)
              if (PlanningFsmService.stateByStageId[id] != null)
                PlanningFsmService.stateByStageId[id]!,
          };
          return [_stateLeaf(states)];
        }
        return [_always];

      case 'stage_id.fold':
      case 'fsm_done':
        final done = value == true;
        final wantsDone = (op == '=') ? done : !done;
        return [
          wantsDone
              ? ['state', '=', '4_completed']
              : ['state', '!=', '4_completed'],
        ];

      case 'name':
        if (op == 'ilike') {
          /// A slot's own text is a free note; the customer is what people
          /// actually search by.
          return [
            '|',
            ['name', 'ilike', value],
            ['partner_id', 'ilike', value],
          ];
        }
        return [leaf];

      case 'date_deadline':
        return [_dateLeaf('end_datetime', op, value)];
      case 'planned_date_begin':
        return [_dateLeaf('start_datetime', op, value)];

      case 'effective_hours':
        return [
          available.contains('intervention_effective_hours')
              ? ['intervention_effective_hours', op, value]
              : _always,
        ];

      case 'user_ids':
      case 'partner_id':
      case 'priority':
      case 'allocated_hours':
      case 'create_date':
      case 'company_id':
      case 'id':
        return [leaf];

      default:
        return [_always];
    }
  }

  /// A date-only bound against a datetime field: make `<=` / `>` mean the
  /// end of that day.
  static List<dynamic> _dateLeaf(String field, String op, dynamic value) {
    if (value is String &&
        RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) &&
        (op == '<=' || op == '>')) {
      return [field, op, '$value 23:59:59'];
    }
    return [field, op, value];
  }

  /// Reshape a `planning.slot` row into the `project.task` row the task
  /// screens already know how to read.
  static Map<String, dynamic> toTaskMap(
    Map<String, dynamic> slot, {
    bool allowMaterial = false,
  }) {
    /// Odoo appends a "💬" (unread-message marker) to a slot's display name.
    String text(dynamic v) =>
        (v is String) ? v.replaceAll('💬', '').trim() : '';

    final state = slot['state']?.toString() ?? '1_draft';
    final stateIndex = int.tryParse(state.split('_').first) ?? 1;
    final role = slot['role_id'];
    final note = text(slot['name']);

    /// The slot's single note carries both: first line = title, the rest =
    /// description (see PlanningFsmService).
    final lines = note.split('\n');
    final title = lines.first.trim();
    final body = lines.length > 1 ? lines.skip(1).join('\n').trim() : '';
    final allocated = (slot['allocated_hours'] as num?)?.toDouble() ?? 0.0;
    final spent =
        (slot['intervention_effective_hours'] as num?)?.toDouble() ?? 0.0;
    final id = (slot['id'] as num).toInt();

    return {
      'id': id,
      'name': title.isNotEmpty
          ? title
          : (text(slot['display_name']).isNotEmpty
                ? text(slot['display_name'])
                : 'Visit #$id'),
      'project_id': (role is List && role.length >= 2)
          ? role
          : [0, 'Field Service'],
      'stage_id': [stateIndex, stageLabelByState[state] ?? 'New'],
      'user_ids': slot['user_ids'] is List ? slot['user_ids'] : <dynamic>[],
      'partner_id': slot['partner_id'],
      'planned_date_begin': slot['start_datetime'],
      'date_deadline': slot['end_datetime'],
      'priority': slot['priority']?.toString() ?? '0',
      'description': body,
      'allocated_hours': allocated,
      'effective_hours': spent,
      'remaining_hours': allocated - spent,
      'subtask_effective_hours': 0.0,
      'total_hours_spent': spent,
      'create_date': slot['create_date'],
      'date_last_stage_update': slot['write_date'],
      'company_id': slot['company_id'],
      'sequence': slot['sequence'] ?? 0,
      'under_warranty': slot['under_warranty'] == true,
      'is_fsm': true,
      'active': true,
      'tag_ids': <dynamic>[],
      'parent_id': false,

      /// The timer needs timesheets on Field Service (the sale-timesheet
      /// add-on). Odoo 20's own workflow is Start -> Complete: "Mark as
      /// done" only applies once a visit has actually been started
      /// (`stage_id`/`stageId` above carries the raw state index -- 1/2
      /// draft/published, 3 in_progress, 4 completed -- so the detail
      /// screen can show "Start Visit" instead until then).
      'display_timesheet_timer': slot['allow_timesheets'] == true,
      'display_mark_as_done_primary': state == '3_in_progress',
      'display_mark_as_done_secondary': false,

      /// Odoo 20's own computed gate for the Sign Report button
      /// (`show_sign_report`) -- superseded in-app by native signature
      /// capture instead of the 17-19 portal webview, but the same flag
      /// decides when it's worth offering at all. "Send Report" (download
      /// the PDF + hand it to the OS share sheet) is only worth offering
      /// under the same condition: there's nothing to send otherwise.
      'signed_by': slot['worksheet_signed_by'],
      'display_sign_report_secondary': slot['show_sign_report'] == true,
      'display_send_report_secondary': slot['show_sign_report'] == true,

      /// A worksheet is only meaningful once a template is configured on
      /// the visit (`worksheet_template_id`) -- its actual fields are the
      /// `worksheet_properties` Properties field, read separately by
      /// WorksheetService's planning branch.
      'worksheet_template_id': slot['worksheet_template_id'],
      'allow_worksheets':
          slot['worksheet_template_id'] is List &&
          (slot['worksheet_template_id'] as List).isNotEmpty,

      /// Materials only make sense once Sales is wired in on top of Field
      /// Service -- see [hasSaleLinePlanningSlotLink].
      'allow_material': allowMaterial,

      'travel_time_in': slot['travel_time_in'],
      'travel_time_out': slot['travel_time_out'],
      'travel_distance_in': slot['travel_distance_in'],
      'travel_distance_out': slot['travel_distance_out'],
    };
  }
}
