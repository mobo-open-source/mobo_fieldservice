import 'odoo_session_manager.dart';

/// One of the signed-in user's employee records. Odoo employees belong to a
/// single company, so a user working across companies can have several.
class OwnEmployee {
  /// Employee record id (`hr.employee` or `hr.employee.public`).
  final int id;
  /// Id of the company the employee belongs to, if known.
  final int? companyId;
  /// Display name of the company the employee belongs to, if known.
  final String? companyName;

  const OwnEmployee({required this.id, this.companyId, this.companyName});
}

/// Finds the signed-in user's own employee records across companies.
///
/// Odoo itself only ever resolves "the" employee for ONE company (the active
/// one), so a request scoped to a single company can't see an employee that
/// lives in another company the user also has. Looking across all of the
/// user's companies lets callers pick the right one deliberately.
class OwnEmployeeResolver {
  const OwnEmployeeResolver._();

  /// The user's active employees across [allowedCompanyIds]; empty when there
  /// are none or they can't be read.
  ///
  /// A plain internal user may be refused `hr.employee` outright (it only
  /// exposes `hr.employee.public` to them), so both are tried.
  static Future<List<OwnEmployee>> find({
    required int userId,
    required List<int> allowedCompanyIds,
    int? companyId,
  }) async {
    for (final model in const ['hr.employee', 'hr.employee.public']) {
      try {
        final rows = await OdooSessionManager.callKwWithCompany(
          {
            'model': model,
            'method': 'search_read',
            'args': [
              [
                ['user_id', '=', userId],
                ['active', '=', true],
              ],
            ],
            'kwargs': {
              'fields': ['id', 'company_id'],
              'limit': 20,
            },
          },
          companyId: companyId,
          allowedCompanyIds: allowedCompanyIds,
        );
        if (rows is! List || rows.isEmpty) continue;

        return [
          for (final row in rows.whereType<Map>())
            () {
              final company = row['company_id'];
              final hasCompany = company is List && company.isNotEmpty;
              return OwnEmployee(
                id: (row['id'] as num).toInt(),
                companyId: hasCompany ? (company[0] as num).toInt() : null,
                companyName: hasCompany && company.length > 1
                    ? company[1].toString()
                    : null,
              );
            }(),
        ];
      } catch (_) {
        // Not readable (or the model is missing) — try the next one.
      }
    }
    return const [];
  }

  /// The employee to act as: the one belonging to the first company in
  /// [preferredCompanyIds] that has one, else the first employee given. Null
  /// only when [employees] is empty.
  static OwnEmployee? pick(
    List<OwnEmployee> employees,
    List<int?> preferredCompanyIds,
  ) {
    if (employees.isEmpty) return null;
    for (final company in preferredCompanyIds) {
      if (company == null) continue;
      for (final e in employees) {
        if (e.companyId == company) return e;
      }
    }
    return employees.first;
  }
}
