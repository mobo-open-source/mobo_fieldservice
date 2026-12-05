import 'package:flutter/foundation.dart';

import 'module_probe.dart';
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

  /// Message shown for features that have no Odoo 20 counterpart.
  static const String unsupportedMessage =
      'This is not available on Odoo 20 yet.';

  /// Cached detection result: true on Odoo 20 (Planning-based), false on Odoo 17-19, null until detected.
  static bool? _planning;

  /// Synchronous view of [isPlanning] for widgets that can't await. Only
  /// true once detection has completed (any task fetch does this first).
  static bool get isPlanningCached => _planning == true;

  /// [isPlanningCached] as a listenable, for widgets built before detection
  /// finishes that must follow it -- the bottom nav label and app bar title
  /// ("Shift" on Odoo 20) and the Task tab's content. False until
  /// [isPlanning] confirms Odoo 20, and again after [reset].
  static final ValueNotifier<bool> planningNotifier = ValueNotifier<bool>(
    false,
  );
  /// Cached field names of `planning.slot` on this server, or null until read.
  static Set<String>? _slotFieldNames;
  /// Cached result of [hasAnalyticLineSlotLink]; null until a definite answer is known.
  static bool? _hasAnalyticLineSlotLink;
  /// Cached result of [hasSaleLinePlanningSlotLink]; set only once it is true.
  static bool? _hasSaleLinePlanningSlotLink;

  /// Tests only: act as if detection found Odoo 20 ([planning]) or not.
  @visibleForTesting
  static void debugSetPlanning(bool planning) {
    _planning = planning;
    planningNotifier.value = planning;
  }

  /// Forget the detection — call on logout / account switch, like the other
  /// per-server caches in [OdooSessionManager].
  static void reset() {
    _clearCaches();
    _scope = null;
    planningNotifier.value = false;
  }

  /// Clears every cached server answer without touching [_scope].
  static void _clearCaches() {
    _isPlanningManagerCache = null;
    _planning = null;
    _slotFieldNames = null;
    _hasAnalyticLineSlotLink = null;
    _hasSaleLinePlanningSlotLink = null;
  }

  /// The login (server, database, user) the cached answers belong to.
  ///
  /// They used to be dropped only on logout / account switch. A plain new
  /// login (e.g. into a freshly created database) kept the previous
  /// database's list of shift fields -- so the Shift list asked the new
  /// database for `project_id`, which it doesn't have without Project
  /// Planning, and Odoo refused the whole read ("Invalid field
  /// 'project_id' on 'planning.slot'"). A request still running from the
  /// old login could also refill a cache just after it was cleared. Every
  /// answer is now tied to the login it was read for.
  static String? _scope;

  /// Drops answers read for another login; returns the current one.
  static Future<String?> _syncScope() async {
    final s = await OdooSessionManager.getCurrentSession();
    final scope = s == null ? null : '${s.serverUrl}|${s.database}|${s.userId}';
    if (scope != _scope) {
      _clearCaches();
      _scope = scope;
    }
    return scope;
  }

  /// Forget the shift fields, so the next read asks the server again -- for
  /// a read Odoo refused because a field isn't there (any more).
  static void forgetSlotFields() => _slotFieldNames = null;

  /// Forgets which fields and links the server has (a module may have been
  /// installed meanwhile -- see OdooSessionManager.recheckServer), keeping
  /// the Odoo series: Field Service on shifts stays on shifts.
  static void forgetServerFields() {
    _slotFieldNames = null;
    _hasAnalyticLineSlotLink = null;
    _hasSaleLinePlanningSlotLink = null;
    _isPlanningManagerCache = null;
  }

  /// Cached result of [isPlanningManager]; null until a definite answer is known.
  static bool? _isPlanningManagerCache;

  /// Whether the signed-in user is a Planning manager. Odoo shows billing
  /// switches such as Under Warranty only to them. A definite answer is
  /// cached; if the check itself fails the answer is "no" (not cached), so a
  /// billing-affecting option is never exposed by mistake.
  static Future<bool> isPlanningManager() async {
    final scope = await _syncScope();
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
      if (result is bool) {
        if (_scope == scope) _isPlanningManagerCache = result;
        return result;
      }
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
    final scope = await _syncScope();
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
      final has = info is Map && info.containsKey('planning_slot_id');
      if (_scope == scope) _hasAnalyticLineSlotLink = has;
      return has;
    } catch (_) {
      // Not cached: one dropped request must not hide the link for the
      // rest of the session.
      return false;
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
    final scope = await _syncScope();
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
      if (has && _scope == scope) _hasSaleLinePlanningSlotLink = true;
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
    final scope = await _syncScope();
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
        final names = {for (final k in info.keys) k.toString()};
        // Not kept if the login changed while this was being read.
        if (_scope == scope) _slotFieldNames = names;
        return names;
      }
    } catch (_) {}

    // Unknown: fall back to the fields every Planning install has.
    return PlanningDomain.coreFields.toSet();
  }

  /// True when the connected server has Planning-based Field Service
  /// (Odoo 20) and no `industry_fsm`.
  static Future<bool> isPlanning() async {
    final scope = await _syncScope();
    final known = _planning;
    if (known != null) return known;
    try {
      // For every user: Odoo shows the module list to administrators only,
      // and a technician's refused check used to read as "Odoo 17-19" on an
      // Odoo 20 server (see ModuleProbe).
      final names = await ModuleProbe.installed(const [
        'industry_fsm',
        'planning_field_service',
      ]);
      final planning =
          !names.contains('industry_fsm') &&
          names.contains('planning_field_service');
      if (_scope == scope) {
        _planning = planning;
        planningNotifier.value = planning;
      }
      return planning;
    } catch (_) {
      // Couldn't tell — assume the classic backend and retry next time.
      return false;
    }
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
    final allowMaterial = await hasSaleLinePlanningSlotLink();
    return rawRows
        .map(
          (row) => PlanningDomain.toTaskMap(row, allowMaterial: allowMaterial),
        )
        .toList();
  }

  /// Counts the field-service tasks matching [domain].
  ///
  /// On Odoo 20 the domain is translated by [PlanningDomain.translate] and counted on `planning.slot`.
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

  /// `planning.slot` fields read for the task screens.
  ///
  /// The optional ones are filtered against [FsmGateway.slotFieldNames] before the read, because
  /// Odoo fails a whole read on one unknown field.
  static const List<String> slotFields = [
    'id',
    'name',
    'display_name',
    'role_id',

    // Only with `project_forecast` — when present it is the visit's
    // "Project" (see [PlanningDomain.toTaskMap]).
    'project_id',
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

    // Core `planning_field_service` fields (every Field Service install
    // has them), used to drive the Sign Report button and the read-only
    // travel-time info row. Filtered against [slotFieldNames] like every
    // other optional field above, so a server without them just omits the
    // read instead of failing it.
    'show_sign_report',
    'worksheet_signed_by',
    'worksheet_template_id',
    'travel_time_in',
    'travel_time_out',
    'travel_distance_in',
    'travel_distance_out',

    // Only present with Sales wired in (base `sale_planning`, or the
    // Field-Service/Sale/Timesheet bridge) -- the sale order materials
    // are read from.
    'sale_order_id',
  ];

  /// Matches no record / every record. Used for task-only conditions, so a
  /// domain keeps its exact `|` / `&` / `!` structure when a leaf is dropped.
  static const List<dynamic> _never = ['id', '=', 0];
  static const List<dynamic> _always = ['id', '>', 0];

  /// Maps a lower-case word found in a task stage name to the `planning.slot` state it stands for.
  ///
  /// Matching is by substring, so `Planned` and `Scheduled` both resolve to the published state.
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

  /// Task-style stage label shown for each `planning.slot` state.
  static const Map<String, String> stageLabelByState = {
    '1_draft': 'New',
    '2_published': 'Planned',
    '3_in_progress': 'In Progress',
    '4_completed': 'Done',
  };

  /// What Odoo 20's own Planning lists (My Planning, Schedule by Resource,
  /// Open Shifts, ...) apply to every `planning.slot` search: only slots that
  /// are actually scheduled. Slots with no start/end date are "to schedule"
  /// and live in the Gantt's side panel, not in these lists. (Read from the
  /// actions in a live Odoo 20 database: `sale_planning` / `planning` set
  /// exactly this domain on them.) Matching it is what keeps the app's
  /// "no filter" list and count equal to the web client's.
  ///
  /// There is deliberately no customer requirement: those lists show slots
  /// without a customer too, and forcing `partner_id != false` made the app
  /// show fewer (302) than the web (394).
  static const List<dynamic> scheduledOnly = [
    ['start_datetime', '!=', false],
    ['end_datetime', '!=', false],
  ];

  /// True when [domain] looks a specific record up by id. Such a lookup must
  /// never be narrowed by [scheduledOnly]: a visit created without dates is
  /// still a real visit the user has to be able to open.
  static bool _isIdLookup(List<dynamic> domain) => domain.any(
    (t) =>
        t is List &&
        t.length == 3 &&
        t[0] == 'id' &&
        (t[1] == '=' || t[1] == 'in'),
  );

  /// Translate a `project.task` domain into a `planning.slot` one.
  ///
  /// Odoo 17-19 never reach this: [FsmGateway] only translates when
  /// [FsmGateway.isPlanning] is true, otherwise the `project.task` domain is
  /// sent as it is.
  static List<dynamic> translate(
    List<dynamic> domain, [
    Set<String> available = const {},
  ]) {
    final out = <dynamic>[if (!_isIdLookup(domain)) ...scheduledOnly];
    for (final token in domain) {
      if (token is String) {
        // Operators ('&', '|', '!') pass straight through.
        out.add(token);
      } else if (token is List && token.length == 3) {
        out.addAll(_leaf(token, available));
      }
    }

    // Prefix notation ANDs top-level terms implicitly, so appending is
    // enough.
    return out;
  }

  /// Returns the slot states that the stage-name word(s) in [value] stand for.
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

  /// Builds a `state in` leaf for [states], or a never-matching leaf when there are none.
  static List<dynamic> _stateLeaf(Set<String> states) =>
      states.isEmpty ? _never : ['state', 'in', states.toList()];

  /// Translates one `project.task` domain [leaf] into the equivalent `planning.slot` terms.
  ///
  /// Task-only conditions with no slot counterpart become always-true terms (or never-true for
  /// archived records); [available] lists the slot fields this server has.
  static List<dynamic> _leaf(List<dynamic> leaf, Set<String> available) {
    final field = leaf[0].toString();
    final op = leaf[1].toString();
    final value = leaf[2];

    switch (field) {
      // Task-only structure with no slot equivalent: always satisfied.
      case 'is_fsm':
      case 'project_id':
      case 'has_template_ancestor':
      case 'has_project_template':
      case 'display_in_project':
      case 'parent_id':
      case 'task_id.is_fsm':
        return [_always];

      // Slots can't be archived.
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
          // A slot's own text is a free note; the customer is what people
          // actually search by.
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
      case 'resource_ids':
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
    // Odoo appends a "💬" (unread-message marker) to a slot's display name.
    String text(dynamic v) =>
        (v is String) ? v.replaceAll('💬', '').trim() : '';

    final state = slot['state']?.toString() ?? '1_draft';
    final stateIndex = int.tryParse(state.split('_').first) ?? 1;
    final role = slot['role_id'];

    // With `project_forecast` the slot has a real project (the key is only
    // in the row when the server has the field — reads are filtered by
    // [FsmGateway.slotFieldNames]). Then "Project" is that project, or
    // empty when the visit has none — never the role, whose id would be
    // mistaken for a project id when the visit is saved.
    final hasProjectField = slot.containsKey('project_id');
    final project = slot['project_id'];
    final note = text(slot['name']);

    // The slot's single note carries both: first line = title, the rest =
    // description (see PlanningFsmService).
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
      'project_id': hasProjectField
          ? ((project is List && project.length >= 2) ? project : false)
          : (role is List && role.length >= 2)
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

      // The timer needs timesheets on Field Service (the sale-timesheet
      // add-on). Odoo 20's own workflow is Start -> Complete: "Mark as
      // done" only applies once a visit has actually been started
      // (`stage_id`/`stageId` above carries the raw state index -- 1/2
      // draft/published, 3 in_progress, 4 completed -- so the detail
      // screen can show "Start Visit" instead until then).
      'display_timesheet_timer': slot['allow_timesheets'] == true,
      'allow_timesheets': slot['allow_timesheets'] == true,
      'display_mark_as_done_primary': state == '3_in_progress',
      'display_mark_as_done_secondary': false,

      // Odoo 20's own computed gate for the Sign Report button
      // (`show_sign_report`) -- superseded in-app by native signature
      // capture instead of the 17-19 portal webview, but the same flag
      // decides when it's worth offering at all. "Send Report" (download
      // the PDF + hand it to the OS share sheet) is only worth offering
      // under the same condition: there's nothing to send otherwise.
      'signed_by': slot['worksheet_signed_by'],
      'display_sign_report_secondary': slot['show_sign_report'] == true,
      'display_send_report_secondary': slot['show_sign_report'] == true,

      // A worksheet is only meaningful once a template is configured on
      // the visit (`worksheet_template_id`) -- its actual fields are the
      // `worksheet_properties` Properties field, read separately by
      // WorksheetService's planning branch.
      'worksheet_template_id': slot['worksheet_template_id'],
      'allow_worksheets':
          slot['worksheet_template_id'] is List &&
          (slot['worksheet_template_id'] as List).isNotEmpty,

      // Materials only make sense once Sales is wired in on top of Field
      // Service -- see [hasSaleLinePlanningSlotLink].
      'allow_material': allowMaterial,

      'travel_time_in': slot['travel_time_in'],
      'travel_time_out': slot['travel_time_out'],
      'travel_distance_in': slot['travel_distance_in'],
      'travel_distance_out': slot['travel_distance_out'],
    };
  }
}
