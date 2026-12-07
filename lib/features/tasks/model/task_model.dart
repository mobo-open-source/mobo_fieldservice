/// A Field Service task (Odoo `project.task`) or, on Odoo 20, a planned visit
/// (`planning.slot`), normalised into one immutable shape.
///
/// Built from a read() map by [TaskModel.fromMap]. Dates are kept both as
/// display strings (`scheduledStart`, `deadline`, ...) and as parsed local
/// [DateTime]s (`plannedDateBegin`, `plannedDateEnd`).
class TaskModel {
  /// Odoo record id.
  final int id;
  /// Task title.
  final String name;
  /// Display name of the project; empty when none.
  final String projectName;
  /// Display name of the current stage; empty when none.
  final String stageName;

  /// Odoo 17+ task state (`01_in_progress`, `1_done`, `1_canceled`, ...);
  /// empty when the server has none (Odoo 16) or on Odoo 20 shifts. A task
  /// is finished by its state, not its stage: "Mark as Done" leaves the
  /// stage where it was, and Odoo shows the task as Done.
  final String state;
  /// Comma-joined display names of the assignees.
  final String assigneeName;
  /// Creation date as `YYYY-MM-DD`; empty when unknown.
  final String createDate;
  /// Display name of the customer.
  final String partnerName;
  /// Customer street address.
  final String partnerStreet;
  /// Customer city.
  final String partnerCity;
  /// Customer country name.
  final String partnerCountry;
  /// Customer phone number.
  final String partnerPhone;
  /// Customer email address.
  final String partnerEmail;
  /// Planned start formatted for display in local time (e.g. `Nov 6, 2026  9:30 AM`).
  final String scheduledStart;
  /// Planned end (the Odoo deadline datetime) formatted for display in local time.
  final String scheduledEnd;
  /// Deadline date as `YYYY-MM-DD`; empty when none.
  final String deadline;
  /// Priority from 0 (normal) upward; shown as stars.
  final int priority;
  /// Task description as returned by Odoo (may contain HTML).
  final String description;
  /// Hours allocated to the task.
  final double allocatedHours;
  /// Hours already logged on the task itself.
  final double effectiveHours;
  /// Allocated hours minus hours spent.
  final double remainingHours;
  /// Hours logged on sub-tasks.
  final double subtaskEffectiveHours;
  /// Total hours logged, including sub-tasks.
  final double totalHoursSpent;
  /// Comma-joined tag names; see `kanbanTagsOf` to split them.
  final String tagNames;
  /// Whether the task is flagged as covered by warranty.
  final bool underWarranty;
  /// Id of the worksheet template, or null when none is set.
  final int? worksheetTemplateId;
  /// Display name of the worksheet template; empty when none.
  final String worksheetTemplateName;
  /// Whether Odoo offers the timesheet timer buttons for the task right now.
  final bool displayTimesheetTimer;

  /// Whether the task's project allows timesheets at all — the real rule for
  /// logging a line by hand. Unlike [displayTimesheetTimer] (which only says
  /// whether the timer buttons are on offer, and which Odoo switches off in
  /// some task states) it doesn't come and go, so the Timesheet tab's Add
  /// button follows this one.
  final bool allowTimesheets;
  /// Whether the "Send Report" action should be offered.
  final bool displaySendReport;
  /// Whether the "Sign Report" action should be offered.
  final bool displaySignReport;

  /// Odoo 20: who signed the visit's report; empty when it isn't signed yet.
  final String signedBy;
  /// Whether the visit report has been signed.
  bool get isSigned => signedBy.isNotEmpty;

  /// Done / Cancelled in Odoo, whatever stage the task sits in.
  bool get isDone => state == '1_done';
  /// Whether the task is cancelled in Odoo, whatever stage it sits in.
  bool get isCancelled => state == '1_canceled';

  /// What the card's badge says: "Done" / "Cancelled" for a closed task, as
  /// Odoo's form shows it, otherwise the stage.
  String get statusLabel =>
      isDone ? 'Done' : (isCancelled ? 'Cancelled' : stageName);
  /// Odoo's `display_mark_as_done_primary` flag; true once time has been logged.
  final bool displayMarkAsDonePrimary;
  /// Odoo's `display_mark_as_done_secondary` flag; true while no time is logged.
  final bool displayMarkAsDoneSecondary;
  /// Whether an ancestor task is a template (hides "Mark as Done" in Odoo).
  final bool hasTemplateAncestor;
  /// Whether the project is a template (hides "Mark as Done" in Odoo).
  final bool hasProjectTemplate;
  /// Whether the project allows products (materials) on its tasks.
  final bool allowMaterial;
  /// Whether this is a Field Service task.
  final bool isFsm;
  /// Whether the project allows worksheets.
  final bool allowWorksheets;
  /// Number of worksheets already filled in for the task.
  final int worksheetCount;
  /// Odoo project id; null when unset.
  final int? projectId;
  /// Odoo stage id; null when unset.
  final int? stageId;
  /// Odoo customer (partner) id; null when unset.
  final int? partnerId;
  /// `res.users` ids of the assignees.
  final List<int> assigneeIds;
  /// Ids of the task tags.
  final List<int> tagIds;
  /// Planned start as a local [DateTime]; null when unscheduled.
  final DateTime? plannedDateBegin;
  /// Planned end (the deadline datetime) as a local [DateTime]; null when unset.
  final DateTime? plannedDateEnd;
  /// Whether the record is active; false means archived.
  final bool active;

  // Odoo 20 Planning only — travel time/distance either side of the visit.
  /// Travel time to the visit (hours); null on versions without it.
  final double? travelTimeIn;
  /// Travel time back from the visit (hours); null on versions without it.
  final double? travelTimeOut;
  /// Travel distance to the visit; null on versions without it.
  final double? travelDistanceIn;
  /// Travel distance back from the visit; null on versions without it.
  final double? travelDistanceOut;

  // Extra detail fields (Odoo)
  /// Display name of the parent task; empty when none.
  final String parentTaskName;
  /// Display name of the company.
  final String companyName;
  /// Manual ordering value within a stage (see `compareKanbanCards`).
  final int sequence;
  /// Comma-separated CC email addresses.
  final String emailCc;
  /// Assignment date formatted for display in local time.
  final String dateAssign;
  /// Time of the last stage change formatted for display in local time.
  final String dateLastStageUpdate;

  /// Creates a task; optional parameters default to "off" / empty values.
  const TaskModel({
    required this.id,
    required this.name,
    required this.projectName,
    required this.stageName,
    this.state = '',
    required this.assigneeName,
    required this.createDate,
    required this.partnerName,
    required this.partnerStreet,
    required this.partnerCity,
    required this.partnerCountry,
    required this.partnerPhone,
    this.partnerEmail = '',
    required this.scheduledStart,
    required this.scheduledEnd,
    required this.deadline,
    required this.priority,
    required this.description,
    required this.allocatedHours,
    required this.effectiveHours,
    required this.remainingHours,
    this.subtaskEffectiveHours = 0.0,
    this.totalHoursSpent = 0.0,
    required this.tagNames,
    required this.underWarranty,
    this.worksheetTemplateId,
    this.worksheetTemplateName = '',
    this.displayTimesheetTimer = true,
    this.allowTimesheets = true,
    this.displaySendReport = false,
    this.displaySignReport = false,
    this.signedBy = '',
    this.displayMarkAsDonePrimary = false,
    this.displayMarkAsDoneSecondary = false,
    this.hasTemplateAncestor = false,
    this.hasProjectTemplate = false,
    this.allowMaterial = false,
    this.isFsm = false,
    this.allowWorksheets = false,
    this.worksheetCount = 0,
    this.projectId,
    this.stageId,
    this.partnerId,
    this.assigneeIds = const [],
    this.tagIds = const [],
    this.plannedDateBegin,
    this.plannedDateEnd,
    this.active = true,
    this.travelTimeIn,
    this.travelTimeOut,
    this.travelDistanceIn,
    this.travelDistanceOut,
    this.parentTaskName = '',
    this.companyName = '',
    this.sequence = 0,
    this.emailCc = '',
    this.dateAssign = '',
    this.dateLastStageUpdate = '',
  });

  /// Returns a copy with the given fields replaced; omitted fields keep their
  /// current value (so a field cannot be reset to null this way).
  TaskModel copyWith({
    int? id,
    String? name,
    String? projectName,
    String? stageName,
    String? state,
    String? assigneeName,
    String? createDate,
    String? partnerName,
    String? partnerStreet,
    String? partnerCity,
    String? partnerCountry,
    String? partnerPhone,
    String? partnerEmail,
    String? scheduledStart,
    String? scheduledEnd,
    String? deadline,
    int? priority,
    String? description,
    double? allocatedHours,
    double? effectiveHours,
    double? remainingHours,
    double? subtaskEffectiveHours,
    double? totalHoursSpent,
    String? tagNames,
    bool? underWarranty,
    int? worksheetTemplateId,
    String? worksheetTemplateName,
    bool? displayTimesheetTimer,
    bool? allowTimesheets,
    bool? displaySendReport,
    bool? displaySignReport,
    String? signedBy,
    bool? displayMarkAsDonePrimary,
    bool? displayMarkAsDoneSecondary,
    bool? hasTemplateAncestor,
    bool? hasProjectTemplate,
    bool? allowMaterial,
    bool? isFsm,
    bool? allowWorksheets,
    int? worksheetCount,
    int? projectId,
    int? stageId,
    int? partnerId,
    List<int>? assigneeIds,
    List<int>? tagIds,
    DateTime? plannedDateBegin,
    DateTime? plannedDateEnd,
    bool? active,
    double? travelTimeIn,
    double? travelTimeOut,
    double? travelDistanceIn,
    double? travelDistanceOut,
    String? parentTaskName,
    String? companyName,
    int? sequence,
    String? emailCc,
    String? dateAssign,
    String? dateLastStageUpdate,
  }) {
    return TaskModel(
      id: id ?? this.id,
      name: name ?? this.name,
      projectName: projectName ?? this.projectName,
      stageName: stageName ?? this.stageName,
      state: state ?? this.state,
      assigneeName: assigneeName ?? this.assigneeName,
      createDate: createDate ?? this.createDate,
      partnerName: partnerName ?? this.partnerName,
      partnerStreet: partnerStreet ?? this.partnerStreet,
      partnerCity: partnerCity ?? this.partnerCity,
      partnerCountry: partnerCountry ?? this.partnerCountry,
      partnerPhone: partnerPhone ?? this.partnerPhone,
      partnerEmail: partnerEmail ?? this.partnerEmail,
      scheduledStart: scheduledStart ?? this.scheduledStart,
      scheduledEnd: scheduledEnd ?? this.scheduledEnd,
      deadline: deadline ?? this.deadline,
      priority: priority ?? this.priority,
      description: description ?? this.description,
      allocatedHours: allocatedHours ?? this.allocatedHours,
      effectiveHours: effectiveHours ?? this.effectiveHours,
      remainingHours: remainingHours ?? this.remainingHours,
      subtaskEffectiveHours:
          subtaskEffectiveHours ?? this.subtaskEffectiveHours,
      totalHoursSpent: totalHoursSpent ?? this.totalHoursSpent,
      tagNames: tagNames ?? this.tagNames,
      underWarranty: underWarranty ?? this.underWarranty,
      worksheetTemplateId: worksheetTemplateId ?? this.worksheetTemplateId,
      worksheetTemplateName:
          worksheetTemplateName ?? this.worksheetTemplateName,
      displayTimesheetTimer:
          displayTimesheetTimer ?? this.displayTimesheetTimer,
      allowTimesheets: allowTimesheets ?? this.allowTimesheets,
      displaySendReport: displaySendReport ?? this.displaySendReport,
      displaySignReport: displaySignReport ?? this.displaySignReport,
      signedBy: signedBy ?? this.signedBy,
      displayMarkAsDonePrimary:
          displayMarkAsDonePrimary ?? this.displayMarkAsDonePrimary,
      displayMarkAsDoneSecondary:
          displayMarkAsDoneSecondary ?? this.displayMarkAsDoneSecondary,
      hasTemplateAncestor: hasTemplateAncestor ?? this.hasTemplateAncestor,
      hasProjectTemplate: hasProjectTemplate ?? this.hasProjectTemplate,
      allowMaterial: allowMaterial ?? this.allowMaterial,
      isFsm: isFsm ?? this.isFsm,
      allowWorksheets: allowWorksheets ?? this.allowWorksheets,
      worksheetCount: worksheetCount ?? this.worksheetCount,
      projectId: projectId ?? this.projectId,
      stageId: stageId ?? this.stageId,
      partnerId: partnerId ?? this.partnerId,
      assigneeIds: assigneeIds ?? this.assigneeIds,
      tagIds: tagIds ?? this.tagIds,
      plannedDateBegin: plannedDateBegin ?? this.plannedDateBegin,
      plannedDateEnd: plannedDateEnd ?? this.plannedDateEnd,
      active: active ?? this.active,
      travelTimeIn: travelTimeIn ?? this.travelTimeIn,
      travelTimeOut: travelTimeOut ?? this.travelTimeOut,
      travelDistanceIn: travelDistanceIn ?? this.travelDistanceIn,
      travelDistanceOut: travelDistanceOut ?? this.travelDistanceOut,
      parentTaskName: parentTaskName ?? this.parentTaskName,
      companyName: companyName ?? this.companyName,
      sequence: sequence ?? this.sequence,
      emailCc: emailCc ?? this.emailCc,
      dateAssign: dateAssign ?? this.dateAssign,
      dateLastStageUpdate: dateLastStageUpdate ?? this.dateLastStageUpdate,
    );
  }

  /// Street, city and country joined with commas, skipping empty parts.
  String get partnerAddress {
    final parts = [
      partnerStreet,
      partnerCity,
      partnerCountry,
    ].where((s) => s.isNotEmpty).toList();
    return parts.join(', ');
  }

  /// Mirrors Odoo's own `invisible` condition for the primary "Mark as
  /// Done" button exactly:
  /// `not display_mark_as_done_primary or has_template_ancestor or
  /// has_project_template`.
  bool get showMarkAsDonePrimary =>
      displayMarkAsDonePrimary && !hasTemplateAncestor && !hasProjectTemplate;

  /// Mirrors Odoo's `invisible` condition for the secondary button:
  /// `not display_mark_as_done_secondary or has_template_ancestor or
  /// has_project_template`.
  bool get showMarkAsDoneSecondary =>
      displayMarkAsDoneSecondary && !hasTemplateAncestor && !hasProjectTemplate;

  /// This app has one "Mark as Done" action, not two separate buttons in
  /// two form positions like Odoo's desktop view -- so it should appear
  /// whenever *either* of Odoo's two would, and call the same
  /// action_fsm_validate action either way. Reading only one of the two
  /// underlying fields (the bug this replaced) misses every task where the
  /// *other* one is the field actually carrying "yes, offer this" for that
  /// task's current timesheet state.
  bool get showMarkAsDone => showMarkAsDonePrimary || showMarkAsDoneSecondary;

  /// Builds a task from a read() map.
  ///
  /// Tolerant of Odoo's conventions (`false` for empty values, many2one as
  /// `[id, name]`) and of fields that are absent on older versions or on
  /// Odoo 20 visits, which fall back to defaults.
  factory TaskModel.fromMap(Map<String, dynamic> map) {
    /// Display name of a many2one value, or the value as a string; empty when unset.
    String rel(dynamic v) {
      if (v == false || v == null) return '';
      if (v is List && v.length >= 2) return v[1].toString();
      return v.toString();
    }

    /// Reduces an Odoo date / datetime to its `YYYY-MM-DD` part.
    String parseDate(dynamic v) {
      if (v == false || v == null) return '';
      final s = v.toString();
      return s.length >= 10 ? s.substring(0, 10) : s;
    }

    /// Parses an Odoo UTC datetime string into a local [DateTime]; null when unset.
    DateTime? parseOdooDt(dynamic v) {
      if (v == false || v == null) return null;
      final s = v.toString().replaceFirst(' ', 'T');
      return DateTime.tryParse('${s}Z')?.toLocal();
    }

    /// Formats [dt] for display, e.g. `Nov 6, 2026  9:30 AM`.
    String fmt12(DateTime dt) {
      final months = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      final date = '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
      final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final m = dt.minute.toString().padLeft(2, '0');
      final period = dt.hour < 12 ? 'AM' : 'PM';
      return '$date  $h:$m $period';
    }

    /// Extracts an id from a many2one pair or a plain number; null otherwise.
    int? rawId(dynamic v) {
      if (v is List && v.isNotEmpty) return (v[0] as num).toInt();
      if (v is num) return v.toInt();
      return null;
    }

    /// Keeps only the numeric entries of an id list, as ints.
    List<int> rawList(dynamic v) {
      if (v is List) {
        return v.whereType<num>().map((e) => e.toInt()).toList();
      }
      return [];
    }

    final beginDt = parseOdooDt(map['planned_date_begin']);
    final deadlineDt = parseOdooDt(map['date_deadline']);
    final dateAssignDt = parseOdooDt(map['date_assign']);
    final dateLastStageDt = parseOdooDt(map['date_last_stage_update']);

    return TaskModel(
      id: (map['id'] as num).toInt(),
      name: map['name']?.toString() ?? '',
      projectName: rel(map['project_id']),
      stageName: rel(map['stage_id']),
      state: map['state'] is String ? map['state'] as String : '',
      assigneeName: map['user_names']?.toString() ?? '',
      createDate: parseDate(map['create_date']),
      partnerName: rel(map['partner_id']),
      partnerStreet: map['partner_street']?.toString() ?? '',
      partnerCity: map['partner_city']?.toString() ?? '',
      partnerCountry: map['partner_country']?.toString() ?? '',
      partnerPhone: map['partner_phone']?.toString() ?? '',
      partnerEmail: map['partner_email']?.toString() ?? '',
      scheduledStart: beginDt != null ? fmt12(beginDt) : '',
      scheduledEnd: deadlineDt != null ? fmt12(deadlineDt) : '',
      deadline: parseDate(map['date_deadline']),
      priority: int.tryParse(map['priority']?.toString() ?? '0') ?? 0,
      description: map['description'] is String ? map['description'] : '',
      allocatedHours: (map['allocated_hours'] as num?)?.toDouble() ?? 0.0,
      effectiveHours: (map['effective_hours'] as num?)?.toDouble() ?? 0.0,
      remainingHours: (map['remaining_hours'] as num?)?.toDouble() ?? 0.0,
      subtaskEffectiveHours:
          (map['subtask_effective_hours'] as num?)?.toDouble() ?? 0.0,
      totalHoursSpent: (map['total_hours_spent'] as num?)?.toDouble() ?? 0.0,
      tagNames: map['tag_names']?.toString() ?? '',
      underWarranty: map['under_warranty'] == true,
      worksheetTemplateId: rawId(map['worksheet_template_id']),
      worksheetTemplateName: rel(map['worksheet_template_id']),
      displayTimesheetTimer: map['display_timesheet_timer'] != false,
      // Servers that don't report it keep the old behaviour (follow the timer flag).
      allowTimesheets: map.containsKey('allow_timesheets')
          ? map['allow_timesheets'] == true
          : map['display_timesheet_timer'] != false,
      displaySendReport: map['display_send_report_secondary'] == true,
      displaySignReport: map['display_sign_report_secondary'] == true,
      signedBy: map['signed_by'] is String ? (map['signed_by'] as String).trim() : '',

      // Odoo computes these two independently, and (verified against a
      // live server) exactly one of them is ever true for a given task:
      // `_primary` once the task has *some* logged time
      // (total_hours_spent > 0), `_secondary` while it still has none.
      // Both go false once the task is done (fsm_done) or while a
      // timesheet timer is actively running on it (is_timer_running) --
      // Odoo won't offer to complete a task mid-timer. See the
      // `showMarkAsDone*` getters below for how these combine into what
      // this app actually shows.
      displayMarkAsDonePrimary: map['display_mark_as_done_primary'] == true,
      displayMarkAsDoneSecondary: map['display_mark_as_done_secondary'] == true,
      hasTemplateAncestor: map['has_template_ancestor'] == true,
      hasProjectTemplate: map['has_project_template'] == true,
      allowMaterial: map['allow_material'] == true,
      isFsm: map['is_fsm'] == true,
      allowWorksheets: map['allow_worksheets'] == true,
      worksheetCount: (map['worksheet_count'] as num?)?.toInt() ?? 0,
      projectId: rawId(map['project_id']),
      stageId: rawId(map['stage_id']),
      partnerId: rawId(map['partner_id']),
      assigneeIds: rawList(map['user_ids']),
      tagIds: rawList(map['tag_ids']),
      plannedDateBegin: beginDt,
      plannedDateEnd: deadlineDt,
      travelTimeIn: (map['travel_time_in'] as num?)?.toDouble(),
      travelTimeOut: (map['travel_time_out'] as num?)?.toDouble(),
      travelDistanceIn: (map['travel_distance_in'] as num?)?.toDouble(),
      travelDistanceOut: (map['travel_distance_out'] as num?)?.toDouble(),
      // Odoo omits `active` from a record's map entirely when it isn't
      // explicitly requested and happens to already be true on some RPC
      // paths — default true (not `map['active'] == true`) so a task
      // that's actually active doesn't get misread as archived.
      active: map['active'] != false,
      parentTaskName: rel(map['parent_id']),
      companyName: rel(map['company_id']),
      sequence: (map['sequence'] as num?)?.toInt() ?? 0,
      emailCc: map['email_cc'] is String ? map['email_cc'] : '',
      dateAssign: dateAssignDt != null ? fmt12(dateAssignDt) : '',
      dateLastStageUpdate: dateLastStageDt != null
          ? fmt12(dateLastStageDt)
          : '',
    );
  }
}
