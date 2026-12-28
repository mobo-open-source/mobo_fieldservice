import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:geolocator/geolocator.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import '../../../core/services/module_probe.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../core/services/own_employee_resolver.dart';

/// Result of an attendance query or check-in/check-out action.
///
/// Carries the current state plus flags that let the UI explain unusual outcomes
/// (already in that state, stale sessions closed, no employee, company disabled).
class AttendanceStatus {
  /// Whether the user currently has an open attendance.
  final bool isCheckedIn;
  /// Device-local time of the open check-in, or null when not checked in.
  final DateTime? checkInTime;
  /// Id of the open `hr.attendance` record when known (direct-record path only).
  final int? attendanceId;

  /// The server's state already matched what was asked for (the user was
  /// already checked in / out, e.g. from Odoo's web app), so nothing was
  /// created or changed -- the screen only needs to catch up.
  final bool alreadyInState;

  /// Forgotten check-ins (open attendances older than the user's latest
  /// record) that were closed so the new check-in could be recorded.
  final int staleClosed;

  /// The user has no employee record in the active company (Odoo employees
  /// belong to one company), so there is nothing to check in as here -- the
  /// web client hides its check-in button in that case.
  final bool noEmployee;

  /// The user has an employee record, but only in companies that are not
  /// enabled in the app's company selector, so nothing can be checked in as.
  /// [employeeCompanyName] names the company that holds the record.
  final bool companyNotEnabled;
  /// Name of the company holding the employee record; see [companyNotEnabled].
  final String? employeeCompanyName;

  /// Creates a status; only [isCheckedIn] is required, flags default to false.
  const AttendanceStatus({
    required this.isCheckedIn,
    this.checkInTime,
    this.attendanceId,
    this.alreadyInState = false,
    this.staleClosed = 0,
    this.noEmployee = false,
    this.companyNotEnabled = false,
    this.employeeCompanyName,
  });
}

/// Which employee attendance acts as, and in which company.
class _AttendanceTarget {
  /// The employee to act as, in an enabled company. Null when none was found
  /// or the lookup wasn't possible (then the server's own default applies).
  final OwnEmployee? employee;

  /// An employee exists, but only in companies that aren't enabled.
  final bool companyNotEnabled;
  /// Name of the company that holds the employee when [companyNotEnabled] is true.
  final String? disabledCompanyName;

  /// Creates a target; with no arguments the server's own default applies.
  const _AttendanceTarget({
    this.employee,
    this.companyNotEnabled = false,
    this.disabledCompanyName,
  });

  /// Company of the resolved [employee], or null when none was resolved.
  int? get companyId => employee?.companyId;
}

/// Reads and changes the user's attendance (check-in / check-out) in Odoo.
///
/// Prefers Odoo's own web attendance routes and falls back to direct
/// `hr.attendance` record access on servers that lack them.
class CheckInService {
  // ── Odoo's own web check-in/out (the systray button) ────────────────────
  //
  // The web client never touches `hr.attendance` / `hr.employee` itself. It
  // asks two controllers (hr_attendance/controllers/main.py), which resolve
  // the employee through `res.users.employee_id`, apply Odoo's own rules
  // (state from the latest attendance, geolocation, overtime) and run under
  // the caller's rights:
  //   /hr_attendance/attendance_user_data    -> current state (read-only)
  //   /hr_attendance/systray_check_in_out    -> toggles, returns the new state
  // Reading `hr.employee` directly (what this service did before) is refused
  // for a plain internal user, which is what produced the access error for
  // ordinary users. Servers that lack these routes fall back to the old
  // direct-record path below.

  /// Whether [e] means the attendance route does not exist on the server
  /// (HTML 404 page that fails to parse, or an Odoo "Not Found" error).
  static bool _isRouteMissing(Object e) =>
      e is FormatException ||
      (e is OdooException &&
          (e.toString().contains('404') ||
              e.toString().contains('Not Found')));

  /// Which employee to act as, and in which company.
  ///
  /// Odoo's attendance routes act for the employee of ONE company: the first
  /// entry of the `cids` cookie the web client sends — which the app never
  /// sent, so the server fell back to the user's default company and answered
  /// "no employee" whenever the employee lived in another company, even one
  /// the user had enabled. Here the user's employees are looked up across all
  /// their companies; one in an enabled company is used (the active company
  /// first, then any other enabled one), exactly as if that company were
  /// active in Odoo. Only an employee that exists solely in companies that
  /// are NOT enabled is reported as such.
  Future<_AttendanceTarget> _resolveTarget() async {
    try {
      final session = await OdooSessionManager.getCurrentSession();
      if (session == null) return const _AttendanceTarget();
      final selected = session.companyId;
      // The user's companies as the server lists them now (the saved session
      // copy can be stale), so an employee in any of them is found.
      final listed = await OdooSessionManager.getAllowedCompaniesList();
      final all = <int>{
        for (final c in listed)
          if (c['id'] is num) (c['id'] as num).toInt(),
        ...await OdooSessionManager.getSelectedAllowedCompanyIds(),
        selected,
      }.toList();

      final employees = await OwnEmployeeResolver.find(
        userId: session.userId,
        allowedCompanyIds: all,
        companyId: selected,
      );
      // Nothing found (or not readable): let the server decide, as before.
      if (employees.isEmpty) return const _AttendanceTarget();

      final enabled = (await OdooSessionManager.effectiveAllowedCompanyIds(
        selected: selected,
        stored: all,
      )).toSet();
      final usable = employees
          .where((e) => e.companyId == null || enabled.contains(e.companyId))
          .toList();
      if (usable.isEmpty) {
        return _AttendanceTarget(
          companyNotEnabled: true,
          disabledCompanyName: employees.first.companyName,
        );
      }
      return _AttendanceTarget(
        employee: OwnEmployeeResolver.pick(usable, [selected]),
      );
    } catch (_) {
      return const _AttendanceTarget();
    }
  }

  /// Calls an attendance route as if [companyId] were the active company,
  /// the way Odoo's web client does (the `cids` cookie). Without a company
  /// this is the plain call, which the server answers for the user's default
  /// company.
  Future<dynamic> _attendanceRpc(
    String path,
    Map<String, dynamic> params,
    int? companyId,
  ) {
    if (companyId == null) {
      return OdooSessionManager.safeCallRPC(path, 'call', params);
    }
    return OdooSessionManager.callWithSession((client) async {
      final response = await client.httpClient.post(
        Uri.parse(client.baseURL + path),
        headers: {
          'Content-Type': 'application/json',
          'Cookie': 'session_id=${client.sessionId?.id ?? ''}; cids=$companyId',
          ...OdooSessionManager.skipSessionRotationHeader,
        },
        body: jsonEncode({
          'jsonrpc': '2.0',
          'method': 'call',
          'params': params,
          'id': DateTime.now().microsecondsSinceEpoch,
        }),
      );
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) throw const FormatException('Unexpected response');
      final error = decoded['error'];
      if (error != null) {
        if (error is Map && error['code'] == 100) {
          throw OdooSessionExpiredException(error);
        }
        throw OdooException(error);
      }
      return decoded['result'];
    });
  }

  /// Whether the server's attendance answer [web] is about the employee we
  /// mean to act as. Odoo 20 honours the company we ask for; older servers
  /// ignore it and answer for the user's default company — "no employee", or
  /// a different one — which must not be taken as the truth about [wantedId].
  /// With no particular employee in mind, the server's answer stands.
  @visibleForTesting
  static bool answersForEmployee(Map<String, dynamic>? web, int? wantedId) {
    if (web == null) return false;
    if (wantedId == null) return true;
    final got = web['id'];
    return got is num && got.toInt() == wantedId;
  }

  /// The route's answer when it concerns [target]'s employee, else null: the
  /// caller then works on that employee directly through the attendance
  /// records (in the employee's own company), which behaves the same on every
  /// Odoo version.
  Future<Map<String, dynamic>?> _routeDataFor(_AttendanceTarget target) async {
    final web = await _webUserData(target.companyId);
    return answersForEmployee(web, target.employee?.id) ? web : null;
  }

  /// The caller's attendance data, or null when the server has no such route.
  /// An empty map means the user has no employee in the active company.
  Future<Map<String, dynamic>?> _webUserData([int? companyId]) async {
    try {
      final r = await _attendanceRpc(
        '/hr_attendance/attendance_user_data',
        {},
        companyId,
      );
      if (r is Map) return Map<String, dynamic>.from(r);
      return null;
    } catch (e) {
      if (_isRouteMissing(e)) return null;
      rethrow;
    }
  }

  /// Direct-record calls (servers without the web routes) in [companyId].
  Future<dynamic> _kw(Map<String, dynamic> payload, int? companyId) =>
      companyId == null
      ? OdooSessionManager.safeCallKw(payload)
      : OdooSessionManager.callKwWithCompany(
          payload,
          companyId: companyId,
          allowedCompanyIds: [companyId],
        );

  /// Maps the attendance route's user data [d] to an [AttendanceStatus].
  ///
  /// Set [alreadyInState] when the server was already in the requested state.
  AttendanceStatus _statusFromWeb(
    Map<String, dynamic> d, {
    bool alreadyInState = false,
  }) {
    final checkedIn = d['attendance_state'] == 'checked_in';
    return AttendanceStatus(
      isCheckedIn: checkedIn,
      checkInTime: checkedIn ? _odooUtcToLocal(d['last_check_in']) : null,
      alreadyInState: alreadyInState,
    );
  }

  /// Device position for companies that track it (Odoo then records where the
  /// check-in happened). Best effort: without a fix the check-in still goes
  /// through, exactly like the web's "Proceed anyway".
  Future<({double lat, double lon})?> _devicePosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      return (lat: pos.latitude, lon: pos.longitude);
    } catch (_) {
      return null;
    }
  }

  /// Performs the toggle on the server and returns its new state.
  Future<AttendanceStatus> _systrayToggle(
    Map<String, dynamic> current, [
    int? companyId,
  ]) async {
    final pos = current['device_tracking_enabled'] == true
        ? await _devicePosition()
        : null;
    final r = await _attendanceRpc(
      '/hr_attendance/systray_check_in_out',
      {'latitude': pos?.lat ?? false, 'longitude': pos?.lon ?? false},
      companyId,
    );
    if (r is Map && r['attendance_state'] != null) {
      return _statusFromWeb(Map<String, dynamic>.from(r));
    }
    final fresh = await _webUserData(companyId);
    return fresh == null
        ? const AttendanceStatus(isCheckedIn: false)
        : _statusFromWeb(fresh);
  }

  /// Whether `hr_attendance` is installed. Odoo 20 Field Service doesn't need
  /// it, so a server without it simply has no check-in (the dashboard hides
  /// the card) instead of failing on a model that isn't there. Fails open:
  /// if the check can't be made, behave as before.
  Future<bool> isAttendanceInstalled() async {
    try {
      // For every user, not only administrators (see ModuleProbe).
      return await ModuleProbe.isInstalled('hr_attendance');
    } catch (_) {
      return true;
    }
  }

  /// Parses Odoo UTC string → device local DateTime.
  /// Odoo stores all datetimes as UTC ("yyyy-MM-dd HH:mm:ss").
  /// Appending 'Z' tells Dart it's UTC, then .toLocal() converts
  /// to whatever timezone the device (and user) is running in.
  DateTime? _odooUtcToLocal(dynamic raw) {
    if (raw == null || raw == false) return null;
    try {
      final normalized = raw.toString().replaceAll(' ', 'T');
      final utcDt = DateTime.parse('${normalized}Z');
      final local = utcDt.toLocal();
      return local;
    } catch (e) {
      return null;
    }
  }

  /// Converts device local now → UTC string Odoo expects ("yyyy-MM-dd HH:mm:ss").
  String _nowToOdooUtc() {
    final utc = DateTime.now().toUtc();
    final y = utc.year.toString().padLeft(4, '0');
    final mo = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    final h = utc.hour.toString().padLeft(2, '0');
    final mi = utc.minute.toString().padLeft(2, '0');
    final s = utc.second.toString().padLeft(2, '0');
    final result = '$y-$mo-$d $h:$mi:$s';
    return result;
  }

  /// Finds the linked employee id for the current user.
  Future<int?> _getEmployeeId(int userId) async {
    final res = await OdooSessionManager.safeCallKw({
      'model': 'hr.employee',
      'method': 'search_read',
      'args': [
        [
          ['user_id', '=', userId],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'name'],
        'limit': 1,
      },
    });
    if (res is List && res.isNotEmpty) {
      final id = res.first['id'] as int;
      return id;
    }
    return null;
  }

  /// Returns the attendance the employee is currently checked in on, or null.
  ///
  /// This is Odoo's own rule (`hr.employee.attendance_state`): look only at the
  /// employee's LATEST attendance (by check-in, not in the future) and say
  /// "checked in" only when that one is still open. Taking any open record
  /// instead picks up a forgotten, never-closed check-in from days ago, which
  /// Odoo no longer counts as current: closing it with "now" overlaps the
  /// records made since and is refused, so the user could not check out.
  Future<Map<String, dynamic>?> _getOpenAttendance(
    int employeeId, [
    int? companyId,
  ]) async {
    final res = await _kw({
      'model': 'hr.attendance',
      'method': 'search_read',
      'args': [
        [
          ['employee_id', '=', employeeId],
          ['check_in', '<=', _nowToOdooUtc()],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'check_in', 'check_out'],
        'limit': 1,
        'order': 'check_in desc, id desc',
      },
    }, companyId);
    if (res is List && res.isNotEmpty) {
      final latest = Map<String, dynamic>.from(res.first);
      if (latest['check_out'] == false || latest['check_out'] == null) {
        return latest;
      }
    }
    return null;
  }

  /// Closes the employee's forgotten check-ins (open attendances other than
  /// their latest record) and returns how many there were.
  ///
  /// Odoo refuses a new check-in while any attendance is open ("the employee
  /// hasn't checked out since ..."), so one forgotten session locks the user
  /// out for good. Each is closed at its own check-in time: no hours are
  /// invented for a session whose real end is unknown, and the end is never
  /// before the start nor overlapping a later record, which Odoo would reject.
  Future<int> _closeStaleOpenAttendances(
    int employeeId, [
    int? companyId,
  ]) async {
    final res = await _kw({
      'model': 'hr.attendance',
      'method': 'search_read',
      'args': [
        [
          ['employee_id', '=', employeeId],
          ['check_out', '=', false],
        ],
      ],
      'kwargs': {
        'fields': ['id', 'check_in'],
      },
    }, companyId);
    if (res is! List || res.isEmpty) return 0;
    for (final row in res) {
      await _kw({
        'model': 'hr.attendance',
        'method': 'write',
        'args': [
          [row['id']],
          {'check_out': row['check_in']},
        ],
        'kwargs': {},
      }, companyId);
    }
    return res.length;
  }

  /// What to tell the user when the only employee they have is in a company
  /// that isn't enabled.
  static String _notEnabledMessage(String? companyName) =>
      companyName == null
      ? "The company your employee record belongs to isn't enabled. "
            'Enable it in the company selector to check in.'
      : 'Your employee record belongs to $companyName, which isn\'t enabled. '
            'Enable it in the company selector to check in.';

  /// Fetches the current check-in state for the logged-in user.
  Future<AttendanceStatus> fetchCurrentStatus() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) {
      return const AttendanceStatus(isCheckedIn: false);
    }

    final target = await _resolveTarget();
    if (target.companyNotEnabled) {
      return AttendanceStatus(
        isCheckedIn: false,
        companyNotEnabled: true,
        employeeCompanyName: target.disabledCompanyName,
      );
    }

    final web = await _routeDataFor(target);
    if (web != null) {
      // No employee at all: nothing to show, no error.
      return web['id'] == null
          ? const AttendanceStatus(isCheckedIn: false, noEmployee: true)
          : _statusFromWeb(web);
    }

    final employeeId =
        target.employee?.id ?? await _getEmployeeId(session.userId);
    if (employeeId == null) {
      return const AttendanceStatus(isCheckedIn: false, noEmployee: true);
    }

    final open = await _getOpenAttendance(employeeId, target.companyId);
    if (open != null) {
      final checkInLocal = _odooUtcToLocal(open['check_in']);
      return AttendanceStatus(
        isCheckedIn: true,
        checkInTime: checkInLocal,
        attendanceId: open['id'] as int?,
      );
    }

    return const AttendanceStatus(isCheckedIn: false);
  }

  /// Check in: creates a new hr.attendance record with check_in = now UTC --
  /// unless the employee already has an open one (checked in elsewhere), in
  /// which case that one is returned instead: Odoo refuses a second open
  /// attendance ("the employee was already checked in").
  Future<AttendanceStatus> checkIn() async {
    final session = await OdooSessionManager.getCurrentSession();
    if (session == null) throw Exception('No active session.');

    final target = await _resolveTarget();
    if (target.companyNotEnabled) {
      throw Exception(_notEnabledMessage(target.disabledCompanyName));
    }
    final companyId = target.companyId;

    final web = await _routeDataFor(target);
    if (web != null) {
      if (web['id'] == null) {
        throw Exception(
          'No employee record linked to your account. Contact your administrator.',
        );
      }
      // Odoo's toggle acts on the server's state, so only call it when the
      // user really is checked out; otherwise this press would check OUT.
      if (web['attendance_state'] == 'checked_in') {
        return _statusFromWeb(web, alreadyInState: true);
      }
      return _systrayToggle(web, companyId);
    }

    final employeeId =
        target.employee?.id ?? await _getEmployeeId(session.userId);
    if (employeeId == null) {
      throw Exception(
        'No employee record linked to your account. Contact your administrator.',
      );
    }

    final open = await _getOpenAttendance(employeeId, companyId);
    if (open != null) {
      return AttendanceStatus(
        isCheckedIn: true,
        checkInTime: _odooUtcToLocal(open['check_in']),
        attendanceId: open['id'] as int?,
        alreadyInState: true,
      );
    }

    final staleClosed = await _closeStaleOpenAttendances(employeeId, companyId);

    final nowLocal = DateTime.now();
    final nowUtc = _nowToOdooUtc();

    final result = await _kw({
      'model': 'hr.attendance',
      'method': 'create',
      'args': [
        {'employee_id': employeeId, 'check_in': nowUtc},
      ],
      'kwargs': {},
    }, companyId);

    return AttendanceStatus(
      isCheckedIn: true,
      checkInTime: nowLocal,
      attendanceId: result as int?,
      staleClosed: staleClosed,
    );
  }

  /// Check out: writes check_out = now UTC on the open attendance record. If
  /// that record was already closed elsewhere, nothing is written.
  Future<AttendanceStatus> checkOut([int? attendanceId]) async {
    final target = await _resolveTarget();
    if (target.companyNotEnabled) {
      throw Exception(_notEnabledMessage(target.disabledCompanyName));
    }
    final companyId = target.companyId;

    final web = await _routeDataFor(target);
    if (web != null) {
      if (web['attendance_state'] != 'checked_in') {
        return const AttendanceStatus(isCheckedIn: false, alreadyInState: true);
      }
      return _systrayToggle(web, companyId);
    }

    if (attendanceId == null) {
      final current = await fetchCurrentStatus();
      attendanceId = current.attendanceId;
      if (attendanceId == null) {
        return const AttendanceStatus(isCheckedIn: false, alreadyInState: true);
      }
    }

    final still = await _kw({
      'model': 'hr.attendance',
      'method': 'search_read',
      'args': [
        [
          ['id', '=', attendanceId],
          ['check_out', '=', false],
        ],
      ],
      'kwargs': {
        'fields': ['id'],
        'limit': 1,
      },
    }, companyId);
    if (still is List && still.isEmpty) {
      return const AttendanceStatus(isCheckedIn: false, alreadyInState: true);
    }

    final nowUtc = _nowToOdooUtc();

    await _kw({
      'model': 'hr.attendance',
      'method': 'write',
      'args': [
        [attendanceId],
        {'check_out': nowUtc},
      ],
      'kwargs': {},
    }, companyId);

    return const AttendanceStatus(isCheckedIn: false);
  }
}
