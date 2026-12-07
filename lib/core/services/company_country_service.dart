import 'geocoding_service.dart';
import 'odoo_session_manager.dart';

/// The ISO country code of the company the app is working in, used by the
/// geocoder when a customer's address has no country (see
/// [GeocodingService.locate]).
///
/// Read once per login and company, like the other per-server caches:
/// cleared by [OdooSessionManager.resetServerCaches] (login, logout,
/// account switch), and tied to the selected company so switching company
/// reads it again.
class CompanyCountryService {
  CompanyCountryService._();

  /// The login + company the cached [_code] belongs to.
  static String? _scope;

  /// Lower-case two-letter code, '' when the company has no country.
  static String? _code;
  /// In-flight read, shared so concurrent callers trigger a single request.
  static Future<String?>? _pending;

  /// The selected company's country code (lower case, e.g. "in"), '' when
  /// it has none, or null when it can't be read right now (no session,
  /// offline) -- then nothing is cached and the next call asks again.
  static Future<String?> code() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) return null;
    final companyId = await OdooSessionManager.getSelectedCompanyId();
    if (companyId == null) return null;

    final scope =
        '${session.serverUrl}|${session.database}|${session.userId}|$companyId';
    if (scope != _scope) {
      _scope = scope;
      _code = null;
      _pending = null;
    }
    final known = _code;
    if (known != null) return known;

    final pending = _pending ??= _read(companyId);
    try {
      final code = await pending;
      if (code != null && scope == _scope) _code = code;
      return code;
    } finally {
      if (identical(_pending, pending)) _pending = null;
    }
  }

  /// Forget the cached code (login / logout / account switch).
  static void reset() {
    _scope = null;
    _code = null;
    _pending = null;
  }

  /// Reads the country code of company [companyId] from `res.company`; returns null on any failure.
  static Future<String?> _read(int companyId) async {
    try {
      final rows = await OdooSessionManager.callKwWithCompany({
        'model': 'res.company',
        'method': 'search_read',
        'args': [
          [
            ['id', '=', companyId],
          ],
        ],
        'kwargs': {
          // `country_code` is related to `country_id.code` on Odoo 17-20.
          'fields': ['country_code'],
          'limit': 1,
        },
      });
      return codeFrom(rows);
    } catch (_) {
      return null;
    }
  }

  /// The country code in a `res.company` `search_read` answer: '' when the
  /// company has none, null when the answer isn't one.
  static String? codeFrom(dynamic rows) {
    if (rows is! List) return null;
    if (rows.isEmpty || rows.first is! Map) return '';
    return AddressParts.normalizeCountryCode(
      (rows.first as Map)['country_code'],
    );
  }
}
