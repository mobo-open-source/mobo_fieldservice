import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/const/app_colors.dart';

/// Odoo 20 `planning.slot.state` -- the shift status bar of the web form
/// (Draft -> Scheduled -> In Progress -> Completed).
enum ShiftState {
  draft('1_draft', 'Draft'),
  scheduled('2_published', 'Scheduled'),
  inProgress('3_in_progress', 'In Progress'),
  completed('4_completed', 'Completed');

  const ShiftState(this.code, this.label);

  /// The value Odoo stores.
  final String code;

  /// The label Odoo's web client shows.
  final String label;

  /// Returns the state whose Odoo [code] matches, or [ShiftState.draft] when the
  /// code is missing or unknown.
  static ShiftState fromCode(dynamic code) => ShiftState.values.firstWhere(
    (s) => s.code == code,
    orElse: () => ShiftState.draft,
  );

  /// Colour used for this state's badge and accents.
  Color get color => switch (this) {
    ShiftState.draft => AppColors.statusOrange,
    ShiftState.scheduled => AppColors.statusBlue,
    ShiftState.inProgress => AppColors.taskInProgress,
    ShiftState.completed => AppColors.statusGreen,
  };
}

/// A many2one value (`[id, name]`).
@immutable
class ShiftRef {
  /// Database id of the referenced record.
  final int id;
  /// Display name of the referenced record.
  final String name;
  const ShiftRef(this.id, this.name);

  /// Parses an Odoo many2one value (`[id, name]`); returns null for `false`,
  /// null or any other shape.
  static ShiftRef? from(dynamic value) {
    if (value is List && value.length >= 2 && value[0] is num) {
      return ShiftRef((value[0] as num).toInt(), value[1].toString().trim());
    }
    return null;
  }

  /// The `{'id', 'name'}` map the shared pickers work with.
  Map<String, dynamic> toMap() => {'id': id, 'name': name};

  @override
  bool operator ==(Object other) => other is ShiftRef && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// One entry of a shift's Resources (a person or a piece of equipment).
@immutable
class ShiftResource {
  /// Odoo `resource.resource` id.
  final int id;
  /// Display name of the person or equipment.
  final String name;
  /// True for equipment (a material resource), false for a person.
  final bool isMaterial;
  const ShiftResource(this.id, this.name, {this.isMaterial = false});
}

/// An Odoo 20 shift (`planning.slot`), with the fields of the web form:
/// Resources, Project, Task, Customer, Phone, Date, Allocated Time, Role,
/// Priority, Sales Order, Under Warranty, Company and the Note.
///
/// Optional fields only exist when their module is installed (Project and
/// Task come with `project_forecast`, Sales Order with Sales, ...). A row
/// only carries the keys the server really has (reads are filtered by
/// `FsmGateway.slotFieldNames`), so `has*` tells the screens what to show.
@immutable
class ShiftModel {
  /// Database id of the `planning.slot` record.
  final int id;

  /// Odoo's own title for the shift, e.g. "Abigail Peterson - Management".
  final String displayName;

  /// The internal note (`name`).
  final String note;
  /// Current status of the shift.
  final ShiftState state;

  /// Local time.
  final DateTime? start;
  /// End of the shift in local time, or null when not set.
  final DateTime? end;
  /// Planned duration in hours (Odoo's `allocated_hours`).
  final double allocatedHours;
  /// Break time in hours (`break_time`); only meaningful when [hasBreak].
  final double breakTime;
  /// People and equipment assigned to the shift.
  final List<ShiftResource> resources;
  /// Ids of the users (`user_ids`) linked to the shift's resources.
  final List<int> userIds;
  /// Planning role required for the shift.
  final ShiftRef? role;
  /// Project the shift belongs to; only meaningful when [hasProject].
  final ShiftRef? project;
  /// Linked task; only meaningful when [hasTask].
  final ShiftRef? task;
  /// Customer the shift is for.
  final ShiftRef? partner;
  /// Customer phone number; only meaningful when [hasPhone].
  final String partnerPhone;

  /// Filled in by the detail read (street, city, country).
  final String partnerAddress;

  /// 0..3 stars.
  final int priority;
  /// Linked sales order line; only meaningful when [hasSaleLine].
  final ShiftRef? saleLine;
  /// Whether the intervention is under warranty; only meaningful when
  /// [hasWarranty].
  final bool underWarranty;
  /// Company that owns the shift.
  final ShiftRef? company;

  /// Hours recorded in timesheets on this shift (the "Recorded" button).
  final double recordedHours;
  /// Whether timesheets can be recorded on this shift (`allow_timesheets`).
  final bool allowTimesheets;
  /// Whether the worksheet report can be signed or viewed for this shift
  /// (`show_sign_report`).
  final bool showSignReport;
  /// Worksheet template of the shift (`worksheet_template_id`), if any.
  final ShiftRef? worksheetTemplate;
  /// Name of the customer who signed the worksheet report; empty when unsigned.
  final String signedBy;

  /// Whether the server's `planning.slot` has a project field (the `has*` flags
  /// are true only when the row contained that key).
  final bool hasProject;
  /// Whether the server's `planning.slot` has a task field.
  final bool hasTask;
  /// Whether the server's `planning.slot` has a customer phone field.
  final bool hasPhone;
  /// Whether the server's `planning.slot` has a break time field.
  final bool hasBreak;
  /// Whether the server's `planning.slot` has a sales order line field.
  final bool hasSaleLine;
  /// Whether the server's `planning.slot` has an under-warranty field.
  final bool hasWarranty;
  /// Whether the server's `planning.slot` has a priority field.
  final bool hasPriority;

  const ShiftModel({
    required this.id,
    required this.displayName,
    this.note = '',
    this.state = ShiftState.draft,
    this.start,
    this.end,
    this.allocatedHours = 0,
    this.breakTime = 0,
    this.resources = const [],
    this.userIds = const [],
    this.role,
    this.project,
    this.task,
    this.partner,
    this.partnerPhone = '',
    this.partnerAddress = '',
    this.priority = 0,
    this.saleLine,
    this.underWarranty = false,
    this.company,
    this.recordedHours = 0,
    this.allowTimesheets = false,
    this.showSignReport = false,
    this.worksheetTemplate,
    this.signedBy = '',
    this.hasProject = false,
    this.hasTask = false,
    this.hasPhone = false,
    this.hasBreak = false,
    this.hasSaleLine = false,
    this.hasWarranty = false,
    this.hasPriority = false,
  });

  /// Builds a shift from a `planning.slot` row. [resourceNames] resolves the
  /// `resource_ids` (a plain id list in a read).
  factory ShiftModel.fromMap(
    Map<String, dynamic> m, {
    Map<int, ShiftResource> resourceNames = const {},
    String partnerAddress = '',
  }) {
    final resources = <ShiftResource>[
      if (m['resource_ids'] is List)
        for (final r in (m['resource_ids'] as List).whereType<num>())
          resourceNames[r.toInt()] ??
              ShiftResource(r.toInt(), 'Resource #${r.toInt()}'),
    ];
    return ShiftModel(
      id: (m['id'] as num).toInt(),
      displayName: cleanTitle(m['display_name']),
      note: _text(m['name']),
      state: ShiftState.fromCode(m['state']),
      start: parseUtc(m['start_datetime']),
      end: parseUtc(m['end_datetime']),
      allocatedHours: _double(m['allocated_hours']),
      breakTime: _double(m['break_time']),
      resources: resources,
      userIds: [
        if (m['user_ids'] is List)
          for (final u in (m['user_ids'] as List).whereType<num>()) u.toInt(),
      ],
      role: ShiftRef.from(m['role_id']),
      project: ShiftRef.from(m['project_id']),
      task: ShiftRef.from(m['task_id']),
      partner: ShiftRef.from(m['partner_id']),
      partnerPhone: _text(m['partner_phone']),
      partnerAddress: partnerAddress,
      priority: (int.tryParse(m['priority']?.toString() ?? '') ?? 0).clamp(
        0,
        3,
      ),
      saleLine: ShiftRef.from(m['sale_line_id']),
      underWarranty: m['under_warranty'] == true,
      company: ShiftRef.from(m['company_id']),
      recordedHours: _double(m['intervention_effective_hours']),
      allowTimesheets: m['allow_timesheets'] == true,
      showSignReport: m['show_sign_report'] == true,
      worksheetTemplate: ShiftRef.from(m['worksheet_template_id']),
      signedBy: _text(m['worksheet_signed_by']),
      hasProject: m.containsKey('project_id'),
      hasTask: m.containsKey('task_id'),
      hasPhone: m.containsKey('partner_phone'),
      hasBreak: m.containsKey('break_time'),
      hasSaleLine: m.containsKey('sale_line_id'),
      hasWarranty: m.containsKey('under_warranty'),
      hasPriority: m.containsKey('priority'),
    );
  }

  /// The card / detail title: Odoo's display name, falling back to the
  /// note's first line, then to "Shift #id".
  String get title {
    if (displayName.isNotEmpty) return displayName;
    final firstLine = note.split('\n').first.trim();
    return firstLine.isNotEmpty ? firstLine : 'Shift #$id';
  }

  /// Odoo's Publish button: a draft with both dates whose resources are
  /// not only equipment.
  bool get canPublish =>
      state == ShiftState.draft &&
      start != null &&
      end != null &&
      (resources.isEmpty || resources.any((r) => !r.isMaterial));

  /// Odoo's Complete button: in progress, with a customer and dates.
  bool get canComplete =>
      state == ShiftState.inProgress &&
      partner != null &&
      start != null &&
      end != null;

  /// "Nov 17, 8:00 AM → 4:00 PM" (the end date is repeated only when the
  /// shift runs over midnight).
  String get dateRange => formatRange(start, end);

  // ------------------------------------------------------------- helpers

  /// Odoo appends a "💬" marker to a shift's display name when it has a
  /// note.
  static String cleanTitle(dynamic v) =>
      v is String ? v.replaceAll('💬', '').trim() : '';

  /// Returns [v] trimmed when it is a string, otherwise an empty string (Odoo
  /// sends `false` for empty text).
  static String _text(dynamic v) => v is String ? v.trim() : '';

  /// Returns [v] as a double when it is numeric, otherwise 0.
  static double _double(dynamic v) => v is num ? v.toDouble() : 0.0;

  /// Odoo sends datetimes as UTC "YYYY-MM-DD HH:MM:SS" strings (or `false`).
  static DateTime? parseUtc(dynamic v) {
    if (v is! String || v.trim().isEmpty) return null;
    var iso = v.trim().replaceFirst(' ', 'T');
    if (!iso.endsWith('Z')) iso = '${iso}Z';
    return DateTime.tryParse(iso)?.toLocal();
  }

  /// The reverse of [parseUtc]: a local time as Odoo's UTC string.
  static String toOdooUtc(DateTime local) {
    final u = local.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${u.year}-${two(u.month)}-${two(u.day)} '
        '${two(u.hour)}:${two(u.minute)}:${two(u.second)}';
  }

  /// Formats a start/end pair as `MMM d, h:mm a → h:mm a`, repeating the end date
  /// only when it differs from the start date. Handles a missing start or end and
  /// returns an empty string when both are null.
  static String formatRange(DateTime? start, DateTime? end) {
    if (start == null && end == null) return '';
    final day = DateFormat('MMM d');
    final time = DateFormat('h:mm a');
    if (start == null) return '→ ${day.format(end!)}, ${time.format(end)}';
    final from = '${day.format(start)}, ${time.format(start)}';
    if (end == null) return from;
    final sameDay =
        start.year == end.year &&
        start.month == end.month &&
        start.day == end.day;
    final to = sameDay
        ? time.format(end)
        : '${day.format(end)}, ${time.format(end)}';
    return '$from → $to';
  }

  /// "8h", "7h 30m", "45m" -- how Odoo's float_time reads, in words.
  static String formatHours(double hours) {
    final minutes = (hours * 60).round();
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0 && m == 0) return '0h';
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }
}
