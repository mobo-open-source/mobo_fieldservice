import '../../../core/services/geocoding_service.dart';

/// A field service job (task or Odoo 20 shift) as shown on the dashboard list and map.
///
/// Built from an Odoo read of the task/shift plus its customer's address fields.
class DashboardTask {
  /// Record id of the task or shift.
  final int id;
  /// Task title.
  final String name;
  /// Display name of the project, or empty.
  final String projectName;
  /// Display name of the stage, or empty.
  final String stageName;

  /// Odoo 17+ task state (`1_done`, ...); empty on Odoo 20 shifts / Odoo 16.
  final String state;
  /// Comma-separated names of the assigned users.
  final String assigneeName;
  /// Customer name, or empty.
  final String partnerName;
  /// Customer address as "street, city, country" for display.
  final String partnerAddress;
  /// Deadline date as `YYYY-MM-DD`, or empty when none.
  final String deadline;
  /// Planned start time of day in 12-hour format (for example `9:30 AM`), or empty.
  final String scheduledStart;
  /// Deadline time of day in 12-hour format, or empty.
  final String scheduledEnd;
  /// Priority level: 0 = normal, 1/2/3 = star levels.
  final int priority;

  // 0 = normal, 1/2/3 = star levels
  /// Customer latitude, or 0 when unknown.
  final double partnerLat;
  /// Customer longitude, or 0 when unknown.
  final double partnerLng;

  /// The address split into parts (street / town / postcode / state /
  /// country, plus the country's ISO code), for accurate geocoding when the
  /// partner has no stored coordinates.
  final AddressParts addressParts;

  /// True when the coordinates only locate the town / postcode, not the
  /// exact address (see [GeoPrecision.area]).
  final bool locationApproximate;

  const DashboardTask({
    required this.id,
    required this.name,
    required this.projectName,
    required this.stageName,
    this.state = '',
    required this.assigneeName,
    required this.partnerName,
    required this.partnerAddress,
    required this.deadline,
    required this.scheduledStart,
    required this.scheduledEnd,
    required this.priority,
    required this.partnerLat,
    required this.partnerLng,
    this.addressParts = const AddressParts(),
    this.locationApproximate = false,
  });

  /// Creates a task from an Odoo record map.
  ///
  /// Many2one fields (`[id, name]`) are reduced to their names, Odoo UTC datetimes
  /// are converted to local time, and the partner address fields are split into
  /// [addressParts]. Missing values become empty strings or zero.
  factory DashboardTask.fromMap(Map<String, dynamic> map) {
    String rel(dynamic v) {
      if (v == false || v == null) return '';
      if (v is List && v.length >= 2) return v[1].toString();
      return v.toString();
    }

    String assignees(dynamic v) {
      if (v == false || v == null) return '';
      if (v is List) {
        return v
            .whereType<List>()
            .map((e) => e.length >= 2 ? e[1].toString() : '')
            .where((s) => s.isNotEmpty)
            .join(', ');
      }
      return '';
    }

    DateTime? parseOdooDt(dynamic v) {
      if (v == false || v == null) return null;
      final s = v.toString().replaceFirst(' ', 'T');
      return DateTime.tryParse('${s}Z')?.toLocal();
    }

    String fmt12(DateTime dt) {
      final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final m = dt.minute.toString().padLeft(2, '0');
      final period = dt.hour < 12 ? 'AM' : 'PM';
      return '$h:$m $period';
    }

    String parseDate(dynamic v) {
      if (v == false || v == null) return '';
      final s = v.toString();
      return s.length >= 10 ? s.substring(0, 10) : s;
    }

    final beginDt = parseOdooDt(map['planned_date_begin']);
    final endDt = parseOdooDt(map['date_deadline']);

    final street = map['partner_street']?.toString() ?? '';
    final city = map['partner_city']?.toString() ?? '';
    final country = map['partner_country']?.toString() ?? '';
    final parts = [street, city, country].where((s) => s.isNotEmpty).toList();
    final zip = map['partner_zip']?.toString() ?? '';
    final state = map['partner_state']?.toString() ?? '';
    final countryCode = map['partner_country_code'];

    return DashboardTask(
      id: (map['id'] as num).toInt(),
      name: map['name']?.toString() ?? '',
      projectName: rel(map['project_id']),
      stageName: rel(map['stage_id']),
      state: map['state'] is String ? map['state'] as String : '',
      assigneeName: assignees(map['user_ids']),
      partnerName: rel(map['partner_id']),
      partnerAddress: parts.join(', '),
      deadline: parseDate(map['date_deadline']),
      scheduledStart: beginDt != null ? fmt12(beginDt) : '',
      scheduledEnd: endDt != null ? fmt12(endDt) : '',
      priority: int.tryParse(map['priority']?.toString() ?? '0') ?? 0,
      partnerLat: (map['partner_lat'] as num?)?.toDouble() ?? 0.0,
      partnerLng: (map['partner_lng'] as num?)?.toDouble() ?? 0.0,
      addressParts: AddressParts(
        street: street,
        city: city,
        zip: zip,
        state: state,
        country: country,
        countryCode: countryCode is String ? countryCode : '',
      ),
    );
  }

  /// Returns a copy with the customer coordinates set to [lat] and [lng].
  ///
  /// Set [approximate] when the position only locates the town or postcode.
  DashboardTask withCoords(
    double lat,
    double lng, {
    bool approximate = false,
  }) => DashboardTask(
    id: id,
    name: name,
    projectName: projectName,
    stageName: stageName,
    state: state,
    assigneeName: assigneeName,
    partnerName: partnerName,
    partnerAddress: partnerAddress,
    deadline: deadline,
    scheduledStart: scheduledStart,
    scheduledEnd: scheduledEnd,
    priority: priority,
    partnerLat: lat,
    partnerLng: lng,
    addressParts: addressParts,
    locationApproximate: approximate,
  );

  /// What the card's badge says: Done / Cancelled by the task's state (a
  /// done task keeps its stage in Odoo, which shows it as Done), otherwise
  /// the stage.
  String get statusLabel => state == '1_done'
      ? 'Done'
      : (state == '1_canceled' ? 'Cancelled' : stageName);

  /// Whole days from now until [deadline] (negative once past), or null when there is no valid deadline.
  int? get daysRemaining {
    if (deadline.isEmpty) return null;
    final d = DateTime.tryParse(deadline);
    if (d == null) return null;
    return d.difference(DateTime.now()).inDays;
  }

  /// True when everything a task card or map pin shows is identical. Lets a
  /// background refresh that returned the same data skip the rebuild.
  bool sameContentAs(DashboardTask o) =>
      id == o.id &&
      name == o.name &&
      projectName == o.projectName &&
      stageName == o.stageName &&
      state == o.state &&
      assigneeName == o.assigneeName &&
      partnerName == o.partnerName &&
      partnerAddress == o.partnerAddress &&
      deadline == o.deadline &&
      scheduledStart == o.scheduledStart &&
      scheduledEnd == o.scheduledEnd &&
      priority == o.priority &&
      partnerLat == o.partnerLat &&
      partnerLng == o.partnerLng &&
      locationApproximate == o.locationApproximate;

  /// Order-sensitive [sameContentAs] over two lists.
  static bool sameList(List<DashboardTask> a, List<DashboardTask> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!a[i].sameContentAs(b[i])) return false;
    }
    return true;
  }

  /// [sameContentAs] over two lists, ignoring order (matched by id). For the
  /// map, where geocoded pins are appended in the order they resolve rather
  /// than the order the server returns them.
  static bool sameSet(List<DashboardTask> a, List<DashboardTask> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    final byId = {for (final t in b) t.id: t};
    if (byId.length != b.length) return false;
    for (final t in a) {
      final other = byId[t.id];
      if (other == null || !t.sameContentAs(other)) return false;
    }
    return true;
  }
}
