/// One timesheet line (`account.analytic.line`) as shown in the Timesheet list.
///
/// Holds the task / project names and ids, the description, the logged [hours]
/// and the [date] string as returned by Odoo.
class TimesheetEntry {
  final int id;
  final String taskName;
  final String projectName;
  final String description;
  final double hours;
  final String date; /// 'YYYY-MM-DD'
  final int taskId;
  final int projectId;

  /// Odoo 20: the shift (visit) the line was logged on, when it has one.
  /// Kept apart from the task -- a line logged on a shift usually has no
  /// task, and the web shows its Task as empty (grouped under "None").
  final String shiftName;

  const TimesheetEntry({
    required this.id,
    required this.taskName,
    required this.projectName,
    required this.description,
    required this.hours,
    required this.date,
    required this.taskId,
    required this.projectId,
    this.shiftName = '',
  });

  /// Builds an entry from an Odoo record map.
  ///
  /// Many2one fields arrive as `[id, name]` or `false`, so they are unpacked into
  /// a name and an id (empty / 0 when unset). Odoo's `/` placeholder description
  /// is treated as empty, and the speech-bubble marker Odoo adds to shift names
  /// is stripped.
  factory TimesheetEntry.fromMap(Map<String, dynamic> m) {
    String rel(dynamic v) {
      if (v == false || v == null) return '';
      if (v is List && v.length >= 2) return v[1].toString();
      return v.toString();
    }

    int relId(dynamic v) {
      if (v is List && v.isNotEmpty) return (v[0] as num).toInt();
      return 0;
    }

    return TimesheetEntry(
      id: (m['id'] as num).toInt(),
      taskName: rel(m['task_id']),
      projectName: rel(m['project_id']),
      description: m['name'] is String && m['name'] != '/' ? m['name'] as String : '',
      hours: (m['unit_amount'] as num?)?.toDouble() ?? 0.0,
      date: m['date']?.toString() ?? '',
      taskId: relId(m['task_id']),
      projectId: relId(m['project_id']),
      // Odoo marks a shift with a note with "💬" in its name.
      shiftName: rel(m['planning_slot_id']).replaceAll('💬', '').trim(),
    );
  }

  /// What the entry is called on its card: its task, or blank when it has
  /// none -- on every version (no shift name standing in for it, nor a
  /// "No Task" placeholder).
  String get title => taskName;

  /// Odoo 20: the shift shown in small text under the task, telling apart
  /// the shifts that share one task. Nothing when there is no task.
  String get shiftLine => taskName.isNotEmpty ? shiftName : '';

  /// The logged [hours] formatted as `Xh`, `Ym` or `Xh Ym`.
  String get formattedHours {
    // Round the total minutes first, then split into h/m — rounding only
    // the fractional part (e.g. floor(hours) + round(frac * 60)) can land
    // exactly on 60 minutes (e.g. 1.9917h → "1h 60m" instead of "2h 0m"),
    // which is where the list/form views used to disagree with other
    // duration displays in the app for the same stored value.
    final totalMinutes = (hours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  /// The Task group of lines without a task (the web's label).
  static const String noTaskGroup = 'None';

  /// Returns the display group key for a given groupBy mode.
  String groupKey(TimesheetGroupBy groupBy) {
    switch (groupBy) {
      case TimesheetGroupBy.task:
        // Like the web's Group By Task: a line without a task is "None".
        return taskName.isEmpty ? noTaskGroup : taskName;
      case TimesheetGroupBy.day:
        return date.length >= 10 ? date.substring(0, 10) : date;
      case TimesheetGroupBy.week:
        return _weekLabel(date);
      case TimesheetGroupBy.month:
        return _monthLabel(date);
      case TimesheetGroupBy.quarter:
        return _quarterLabel(date);
      case TimesheetGroupBy.year:
        return date.length >= 4 ? date.substring(0, 4) : date;
      case TimesheetGroupBy.none:
        return '';
    }
  }

  /// Labels [date] with its Monday-to-Sunday range, e.g. `Week 03/02 – 09/02`.
  /// Returns [date] unchanged when it cannot be parsed.
  static String _weekLabel(String date) {
    final dt = DateTime.tryParse(date);
    if (dt == null) return date;
    // Monday of the week
    final mon = dt.subtract(Duration(days: dt.weekday - 1));
    final sun = mon.add(const Duration(days: 6));
    return 'Week ${_d(mon)} – ${_d(sun)}';
  }

  /// Labels [date] as an abbreviated month and year, e.g. `Feb 2025`.
  /// Returns [date] unchanged when it cannot be parsed.
  static String _monthLabel(String date) {
    final dt = DateTime.tryParse(date);
    if (dt == null) return date;
    const months = [
      '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[dt.month]} ${dt.year}';
  }

  /// Labels [date] as its calendar quarter, e.g. `Q1 2025`.
  /// Returns [date] unchanged when it cannot be parsed.
  static String _quarterLabel(String date) {
    final dt = DateTime.tryParse(date);
    if (dt == null) return date;
    final q = ((dt.month - 1) ~/ 3) + 1;
    return 'Q$q ${dt.year}';
  }

  /// Formats [dt] as zero-padded `dd/MM`.
  static String _d(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}';
}

/// Ways the timesheet list can be grouped; [none] shows a flat, paged list.
enum TimesheetGroupBy { none, task, day, week, month, quarter, year }

/// Quick date-range filters for the timesheet list.
enum TimesheetDateFilter { all, today, yesterday, thisWeek, thisMonth }

/// Human-readable labels for [TimesheetDateFilter].
extension TimesheetDateFilterLabel on TimesheetDateFilter {
  /// The label shown in the filter sheet for this date filter.
  String get label {
    switch (this) {
      case TimesheetDateFilter.all: return 'All';
      case TimesheetDateFilter.today: return 'Today';
      case TimesheetDateFilter.yesterday: return 'Yesterday';
      case TimesheetDateFilter.thisWeek: return 'This Week';
      case TimesheetDateFilter.thisMonth: return 'This Month';
    }
  }
}

/// Human-readable labels for [TimesheetGroupBy].
extension TimesheetGroupByLabel on TimesheetGroupBy {
  /// The label shown in the filter sheet for this group-by option.
  String get label {
    switch (this) {
      case TimesheetGroupBy.none: return 'None';
      case TimesheetGroupBy.task: return 'Task';
      case TimesheetGroupBy.day: return 'Day';
      case TimesheetGroupBy.week: return 'Week';
      case TimesheetGroupBy.month: return 'Month';
      case TimesheetGroupBy.quarter: return 'Quarter';
      case TimesheetGroupBy.year: return 'Year';
    }
  }
}
