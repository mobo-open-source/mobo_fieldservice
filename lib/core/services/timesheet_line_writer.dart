import 'odoo_session_manager.dart';
import 'own_employee_resolver.dart';

/// Creates `account.analytic.line` (timesheet) records the way Odoo's own
/// web client would, so the server can always find the employee to book the
/// time against.
///
/// Why this exists: `hr_timesheet` fills in the employee itself when none is
/// sent, by searching for the user's active employee among the companies of
/// the request (`env.companies`, i.e. the `allowed_company_ids` context) and
/// raising *"Timesheets must be created with an active employee in the
/// selected companies."* when there is none. The app scopes every request to
/// the single company picked in its header, so a user whose employee record
/// belongs to another of their companies (typically the company of the
/// Field Service project the line is booked on) was refused, even though the
/// same entry saves fine from the backend, where the user has those
/// companies ticked.
///
/// Here the user's own employee is looked up across all their companies and
/// sent explicitly, and the request carries all of the user's companies, so
/// the server's checks see the same picture the backend gives them.
class TimesheetLineWriter {
  const TimesheetLineWriter._();

  /// Creates the line described by [vals] and returns Odoo's result (the new
  /// id). Throws whatever the server throws, so callers keep their existing
  /// error handling.
  ///
  /// An `employee_id` already present in [vals] (a manager booking time for
  /// someone else) is never overridden. The line's company is taken from its
  /// `task_id` (else `project_id`), the same order Odoo itself uses, and is
  /// used to prefer the employee that belongs to it.
  static Future<dynamic> create(Map<String, dynamic> vals) async {
    final session = await OdooSessionManager.getCurrentSession();
    final selected = session?.companyId;

    final userCompanies = <int>{
      ...await OdooSessionManager.getSelectedAllowedCompanyIds(),
      ?selected,
    };

    final line = Map<String, dynamic>.from(vals);
    final lineCompany = await _lineCompanyId(vals);
    final target = lineCompany ?? selected;

    if (!line.containsKey('employee_id') && session != null) {
      final employee = OwnEmployeeResolver.pick(
        await OwnEmployeeResolver.find(
          userId: session.userId,
          allowedCompanyIds: userCompanies.toList(),
          companyId: target,
        ),
        [lineCompany, selected],
      );
      final employeeId = employee?.id;
      if (employeeId != null) line['employee_id'] = employeeId;
    }

    // The line's own company goes first: Odoo treats the first allowed
    // company as the current one (`env.company`), as the web client does.
    final allowed = <int>{?target, ...userCompanies}.toList();
    final payload = {
      'model': 'account.analytic.line',
      'method': 'create',
      'args': [line],
      'kwargs': <String, dynamic>{},
    };
    try {
      return await OdooSessionManager.callKwWithCompany(
        payload,
        companyId: target,
        allowedCompanyIds: allowed,
      );
    } catch (e) {
      // A stale company list in the saved session makes the server refuse the
      // wider scope outright; fall back to the app's normal single-company
      // request rather than failing a save that would have worked.
      if (e.toString().toLowerCase().contains('unauthorized or invalid')) {
        return OdooSessionManager.callKwWithCompany(payload);
      }
      rethrow;
    }
  }

  /// The company the new line will belong to, from its task, else its project
  /// (Odoo: `task.company_id or project.company_id`). Null when neither has
  /// one or they can't be read.
  static Future<int?> _lineCompanyId(Map<String, dynamic> vals) async {
    for (final (model, key) in const [
      ('project.task', 'task_id'),
      ('project.project', 'project_id'),
    ]) {
      final id = vals[key];
      if (id is! num) continue;
      try {
        final rows = await OdooSessionManager.callKwWithCompany({
          'model': model,
          'method': 'read',
          'args': [
            [id.toInt()],
            ['company_id'],
          ],
          'kwargs': {},
        });
        if (rows is List && rows.isNotEmpty && rows.first is Map) {
          final raw = (rows.first as Map)['company_id'];
          if (raw is List && raw.isNotEmpty) return (raw[0] as num).toInt();
        }
      } catch (_) {}
    }
    return null;
  }
}
