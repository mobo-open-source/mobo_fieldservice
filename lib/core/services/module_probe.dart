import 'package:flutter/foundation.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import 'odoo_session_manager.dart';

/// One `call_kw` request, e.g. [OdooSessionManager.safeCallKwWithoutCompany]
/// or a login-time `OdooClient.callKw`.
typedef KwCall = Future<dynamic> Function(Map<String, dynamic> payload);

/// Which Odoo modules and fields a server has -- answered for every user, not
/// only administrators.
///
/// Odoo (17 to 20) lets only administrators read `ir.module.module`
/// (Settings) and `ir.model.fields` (Access Rights). For anyone else -- a
/// technician, Marc Demo -- those reads are refused, and the app used to take
/// the refusal for "not installed" / "no such field": completed tasks were
/// counted by stage instead of state, template tasks crept into the counts,
/// and on Odoo 20 the server could be taken for Odoo 17-19.
///
/// `fields_get` checks no access rights on the model, so any user can call
/// it. Fields are answered from it, and modules -- when the module list is
/// refused -- from a model or field the module adds.
class ModuleProbe {
  const ModuleProbe._();

  /// What each module the app asks about adds: a model (`field` null) or a
  /// field on one. All of them must be there.
  static const Map<String, List<(String model, String? field)>> signatures = {
    'industry_fsm': [('project.task', 'is_fsm')],
    'planning_field_service': [('planning.slot', 'partner_zip')],
    'hr_attendance': [('hr.attendance', null)],
    'hr_timesheet': [('account.analytic.line', 'task_id')],
    'timer': [('timer.timer', null)],
    // Auto-installed once Project Planning (slot project) and Field Service -
    // Sale - Timesheet (company Field Service project) both are.
    'project_timesheet_forecast_field_service_sale': [
      ('planning.slot', 'project_id'),
      ('res.company', 'planning_project_id'),
    ],
  };

  /// Field names per model for the current session; null when the model
  /// doesn't exist. Cleared by [reset] (login, account switch).
  static final Map<String, Set<String>?> _fields = {};

  /// The session's user was refused the module list (not an administrator):
  /// later checks go straight to [signatures].
  static bool _moduleListRefused = false;

  /// Forgets the cached field lists and the "module list refused" flag (login, account switch).
  static void reset() {
    _fields.clear();
    _moduleListRefused = false;
  }

  /// Tests only: act as if the server's [model] had [fields] (null: no such
  /// model).
  @visibleForTesting
  static void debugSetFields(String model, Set<String>? fields) =>
      _fields[model] = fields;

  /// The field names of [model] the user can see, or null when the server
  /// has no such model. Throws when it can't tell (no connection, ...).
  ///
  /// Uses the session unless [call] is given (a login check talking to a
  /// server before its session is saved); only the session's answers are
  /// remembered.
  static Future<Set<String>?> modelFields(String model, {KwCall? call}) async {
    if (call == null && _fields.containsKey(model)) return _fields[model];
    Set<String>? names;
    try {
      final info = await (call ?? OdooSessionManager.safeCallKwWithoutCompany)({
        'model': model,
        'method': 'fields_get',
        'args': [],
        'kwargs': {
          'attributes': ['type'],
        },
      });
      // No answer to the question is not "no such model".
      if (info is! Map) throw const FormatException('Unexpected response');
      names = {for (final k in info.keys) k.toString()};
    } on OdooException catch (e) {
      // The server answered: an unknown model ("KeyError: 'hr.attendance'").
      if (!isMissingModel(e)) rethrow;
      names = null;
    }
    if (call == null) _fields[model] = names;
    return names;
  }

  /// Odoo's answer for a model it doesn't have.
  ///
  /// Told from the type of the fault when Odoo names it: the traceback of
  /// another one, such as its database being down, can mention a KeyError.
  static bool isMissingModel(Object error) {
    final fault = error is OdooException ? error.error : null;
    final data = fault is Map ? fault['data'] : null;
    final name = data is Map ? data['name']?.toString() ?? '' : '';
    if (name.isNotEmpty) {
      return name.endsWith('KeyError') || name.endsWith('NotFound');
    }
    final raw = error.toString();
    return raw.contains('KeyError') ||
        raw.contains("doesn't exist") ||
        raw.contains('does not exist');
  }

  /// Whether [model] has [field] (see [modelFields]).
  static Future<bool> hasField(String model, String field, {KwCall? call}) async =>
      (await modelFields(model, call: call))?.contains(field) ?? false;

  /// Which of [names] are installed (or waiting for an upgrade, which still
  /// means installed and working).
  ///
  /// Administrators get the module list itself. Everyone else gets the answer
  /// from [signatures]; a module with no signature is reported installed, as
  /// the old checks failed open. Throws when the server can't be reached.
  static Future<Set<String>> installed(
    Iterable<String> names, {
    KwCall? call,
  }) async {
    final wanted = names.toSet();
    if (call == null && _moduleListRefused) return fromSignatures(wanted);
    final kw = call ?? OdooSessionManager.safeCallKwWithoutCompany;
    try {
      final rows = await kw({
        'model': 'ir.module.module',
        'method': 'search_read',
        'args': [
          [
            ['name', 'in', wanted.toList()],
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
      // No answer to the question is not "not installed".
      if (rows is! List) throw const FormatException('Unexpected response');
      return {
        for (final r in rows)
          if (r is Map) r['name'].toString(),
      };
    } on OdooException {
      // Not an administrator: Odoo refuses the module list.
      if (call == null) _moduleListRefused = true;
      return fromSignatures(wanted, call: call);
    }
  }

  /// [installed], answered from what each module adds.
  static Future<Set<String>> fromSignatures(
    Set<String> names, {
    KwCall? call,
  }) async {
    final found = <String>{};
    for (final name in names) {
      final needs = signatures[name];
      if (needs == null) {
        found.add(name);
        continue;
      }
      var all = true;
      for (final (model, field) in needs) {
        final fields = await modelFields(model, call: call);
        if (fields == null || (field != null && !fields.contains(field))) {
          all = false;
          break;
        }
      }
      if (all) found.add(name);
    }
    return found;
  }

  /// Whether one module is installed (see [installed]).
  static Future<bool> isInstalled(String name, {KwCall? call}) async =>
      (await installed([name], call: call)).contains(name);
}
