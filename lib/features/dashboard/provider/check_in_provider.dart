import 'package:flutter/material.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import '../../../core/exceptions/app_exceptions.dart';
import '../../../core/utils/silent_refresh_gate.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../services/check_in_service.dart';

/// Whether the signed-in user is currently checked in (has an open attendance record).
enum CheckInStatus { checkedIn, checkedOut }

/// Holds the user's attendance (check-in / check-out) state for the dashboard card.
///
/// The server is the source of truth: actions are applied against what Odoo says
/// now, and background reads silently catch the card up with changes made elsewhere.
/// The card is hidden when `hr_attendance` is missing, and explains the situation
/// when the user lacks access or an employee record.
class CheckInProvider extends ChangeNotifier {
  /// Service that talks to the attendance models on Odoo.
  final CheckInService _service;

  CheckInProvider({CheckInService? service})
    : _service = service ?? CheckInService();

  /// Current attendance status.
  CheckInStatus _status = CheckInStatus.checkedOut;
  /// Time of the open check-in, or null when checked out.
  DateTime? _checkInTime;
  /// Id of the open attendance record, or null when checked out.
  int? _attendanceId;

  /// False when the server has no `hr_attendance` (e.g. Odoo 20 Field
  /// Service): the dashboard then hides the check-in card entirely.
  bool _isAvailable = true;
  bool get isAvailable => _isAvailable;

  /// False when the module is installed but this user lacks the Attendance
  /// "Own attendances" access right: the card then explains it instead of
  /// offering a button that can only fail.
  bool _hasAccess = true;
  bool get hasAccess => _hasAccess;

  /// No employee record in the active company: the card says so instead of
  /// offering a button (Odoo's web client hides it too).
  bool _noEmployee = false;
  bool get noEmployee => _noEmployee;

  /// The user's employee record is only in a company that isn't enabled in
  /// the company selector: the card says which one instead of offering a
  /// button. (An employee in ANY enabled company is used, active or not.)
  bool _companyNotEnabled = false;
  bool get companyNotEnabled => _companyNotEnabled;
  /// Name of the company holding the user's employee record when it is not enabled.
  String? _employeeCompanyName;
  /// Name of the company holding the user's employee record (see [companyNotEnabled]).
  String? get employeeCompanyName => _employeeCompanyName;

  /// Whether the first load has finished, including a definitive refusal such as missing module or access.
  bool _isInitialized = false;

  /// The first load was tried and failed (not a refusal): the next
  /// [refreshIfStale] tries it again.
  bool _initFailed = false;

  /// Whether the first load is in progress (drives the shimmer).
  bool _isInitializing = false;

  /// Whether a pull-to-refresh is in progress.
  bool _isRefreshing = false;

  /// Whether a check-in / check-out action is in progress.
  bool _isLoading = false;

  /// Message of the last failed load or action, or null.
  String? _error;

  /// Throttles and de-duplicates background refreshes.
  final SilentRefreshGate _gate = SilentRefreshGate();

  /// Bumped by [reset] and by every [toggle], so a background status read
  /// that started before either can tell it is out of date and is dropped --
  /// otherwise a slow read could land after the user's own check-in/out and
  /// put the screen back to the old state.
  int _epoch = 0;

  /// Whether the user is currently checked in.
  bool get isCheckedIn => _status == CheckInStatus.checkedIn;
  /// Whether the first load has finished.
  bool get isInitialized => _isInitialized;
  /// Whether the first load is in progress.
  bool get isInitializing => _isInitializing;
  /// Whether a pull-to-refresh is in progress.
  bool get isRefreshing => _isRefreshing;
  /// Whether a check-in / check-out action is in progress.
  bool get isLoading => _isLoading;
  /// Message of the last failed load or action, or null.
  String? get error => _error;

  /// A harmless correction to show once (not an error): e.g. the server
  /// already had the user checked in, so the screen just caught up.
  String? _notice;
  String? get notice => _notice;

  /// Forgets the [notice] once the screen has shown it.
  void clearNotice() => _notice = null;

  /// Time of the current check-in, or null when checked out.
  DateTime? get checkInTime => _checkInTime;

  /// The check-in time as a 12-hour string such as `9:05 AM`, or empty when checked out.
  String get formattedCheckInTime {
    if (_checkInTime == null) return '';
    final h = _checkInTime!.hour;
    final m = _checkInTime!.minute.toString().padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final display = h % 12 == 0 ? 12 : h % 12;
    return '$display:$m $period';
  }

  /// Resets state so the next init() triggers a fresh load with shimmer.
  void reset() {
    _epoch++;
    _gate.invalidate();
    _isAvailable = true;
    _hasAccess = true;
    _noEmployee = false;
    _companyNotEnabled = false;
    _employeeCompanyName = null;
    _isInitialized = false;
    _initFailed = false;
    _isInitializing = false;
    _isRefreshing = false;
    _isLoading = false;
    _status = CheckInStatus.checkedOut;
    _checkInTime = null;
    _attendanceId = null;
    _error = null;
    notifyListeners();
  }

  /// First load — shows full shimmer skeleton. No-op if already loaded.
  Future<void> init() async {
    if (_isInitialized) return;
    _isInitializing = true;
    _error = null;
    notifyListeners();

    try {
      _isAvailable = await _service.isAttendanceInstalled();
      if (!_isAvailable) {
        _isInitialized = true;
        return;
      }
      final status = await _service.fetchCurrentStatus();
      _applyStatus(status);
      _hasAccess = true;
      _isInitialized = true;
      _gate.markFresh();
    } catch (e) {
      if (_isAccessDenied(e)) {
        _hasAccess = false;
        _isInitialized = true;
      } else {
        _initFailed = true;
      }
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  /// Pull-to-refresh — shows shimmer, replaces data when done.
  Future<void> refresh() async {
    if (_isRefreshing || _isLoading) return;
    // A module may have been installed in Odoo meanwhile: ask the server
    // what it has again (see OdooSessionManager.recheckServer).
    OdooSessionManager.recheckServer();

    _isRefreshing = true;
    _error = null;
    notifyListeners();

    try {
      _isAvailable = await _service.isAttendanceInstalled();
      if (_isAvailable) {
        final status = await _service.fetchCurrentStatus();
        _applyStatus(status);
        _hasAccess = true;
        _gate.markFresh();
      }
    } catch (e) {
      if (_isAccessDenied(e)) _hasAccess = false;
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  /// Re-reads the attendance status in the background, so a check-in or
  /// check-out done in Odoo (web client, kiosk, another device) is reflected
  /// when the user comes back to the Dashboard.
  ///
  /// Unlike [refresh] it shows no shimmer and raises no error; a failed read
  /// leaves the card as it was. A no-op until the first load has finished.
  Future<void> refreshIfStale({
    Duration maxAge = SilentRefreshGate.defaultMaxAge,
  }) async {
    if (_isInitializing || _isRefreshing || _isLoading) return;
    // The first load failed (at start-up, a dropped request...): coming back
    // to the Dashboard tries it again instead of waiting for a restart.
    if (!_isInitialized) {
      if (_initFailed) {
        _initFailed = false;
        await init();
      }
      return;
    }
    await _gate.run(() async {
      final epoch = _epoch;
      final available = await _service.isAttendanceInstalled();
      final status = available ? await _service.fetchCurrentStatus() : null;
      // The user checked in/out, or the account/company changed, while this
      // was in flight: it describes the past.
      if (epoch != _epoch) return false;

      final before = _snapshot();
      _isAvailable = available;
      if (status != null) {
        _applyStatus(status);
        _hasAccess = true;
      }
      if (_snapshot() != before) notifyListeners();
      return true;
    }, maxAge: maxAge);
  }

  /// Everything the check-in card displays, as a value that compares by
  /// content (records do), so an unchanged refresh doesn't rebuild.
  (bool, bool, bool, bool, String?, CheckInStatus, DateTime?, int?)
  _snapshot() => (
    _isAvailable,
    _hasAccess,
    _noEmployee,
    _companyNotEnabled,
    _employeeCompanyName,
    _status,
    _checkInTime,
    _attendanceId,
  );

  /// Copies a server-reported [status] into the provider's fields.
  void _applyStatus(AttendanceStatus status) {
    _noEmployee = status.noEmployee;
    _companyNotEnabled = status.companyNotEnabled;
    _employeeCompanyName = status.employeeCompanyName;
    _status = status.isCheckedIn
        ? CheckInStatus.checkedIn
        : CheckInStatus.checkedOut;
    _checkInTime = status.checkInTime;
    _attendanceId = status.attendanceId;
  }

  /// Toggle check-in / check-out.
  ///
  /// The service acts on what the SERVER currently says (the user may have
  /// checked in or out elsewhere), and reports when nothing needed doing --
  /// then the screen just catches up, with a calm note instead of Odoo's
  /// "the employee was already checked in" error.
  Future<void> toggle() async {
    if (_isLoading || _isInitializing || _isRefreshing) return;
    _epoch++;
    _isLoading = true;
    _error = null;
    _notice = null;
    notifyListeners();

    try {
      if (_status == CheckInStatus.checkedOut) {
        final result = await _service.checkIn();
        _status = CheckInStatus.checkedIn;
        _checkInTime = result.checkInTime;
        _attendanceId = result.attendanceId;
        if (result.alreadyInState) {
          _notice =
              'You were already checked in at $formattedCheckInTime. '
              'Your status has been updated.';
        } else if (result.staleClosed > 0) {
          _notice =
              'An earlier check-in that was never closed has been ended, '
              'and you are now checked in.';
        }
      } else {
        // The service resolves the open record itself (Odoo's own check-out
        // finds it server-side), so no id is needed here.
        final result = await _service.checkOut(_attendanceId);
        _status = CheckInStatus.checkedOut;
        _checkInTime = null;
        _attendanceId = null;
        if (result.alreadyInState) {
          _notice =
              'You were already checked out. Your status has been updated.';
        }
      }
    } catch (e) {
      if (_isAccessDenied(e)) _hasAccess = false;
      final message = _friendlyError(e);
      // Only a check-in can race with another check-in. On check-out the same
      // wording means Odoo refused to close the record, which is the real
      // error to show, not a reason to pretend the user is still checked in.
      final wasCheckingIn = _status == CheckInStatus.checkedOut;
      if (wasCheckingIn &&
          message.toLowerCase().contains('already checked in')) {
        // Raced with another check-in: show the real state, not an error.
        try {
          _applyStatus(await _service.fetchCurrentStatus());
          _notice =
              'You were already checked in. Your status has been updated.';
        } catch (_) {
          _error = message;
        }
      } else {
        _error = message;
      }
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Whether [error] is an Odoo access error (the user lacks the Attendance access right).
  bool _isAccessDenied(Object error) {
    if (error is OdooException && error.error is Map) {
      final data = (error.error as Map)['data'];
      if (data is Map && '${data['name']}'.contains('AccessError')) return true;
    }
    return false;
  }

  /// Turns a failed check-in/out into a message that says what actually
  /// went wrong.
  ///
  /// This used to search the *whole stringified exception* for `hr_attendance`
  /// and `not installed`. An Odoo error carries its debug traceback, whose
  /// file paths (`.../addons/hr_attendance/models/...`) contain `hr_attendance`
  /// for ANY failure raised inside the attendance module — so an access
  /// denial, an "already checked in" validation error or a server-side rule
  /// were all reported as "HR Attendance module is not installed", even on a
  /// server where it is installed. Now the error's own type and message are
  /// read, and only a genuinely missing model is reported as a missing module.
  String _friendlyError(Object error) {
    final raw = error.toString();

    if (raw.contains('No internet') || raw.contains('SocketException')) {
      return 'No internet connection. Please check your network.';
    }
    if (error is ServerUnreachableException) return error.message;
    if (error is OdooSessionExpiredException || error is AuthException) {
      return 'Session expired. Please log in again.';
    }
    if (error is Exception && raw.startsWith('Exception: ')) {
      // Our own messages (e.g. "No employee record linked ...").
      return raw.substring('Exception: '.length);
    }

    String? type;
    String? message;
    if (error is OdooException && error.error is Map) {
      final map = error.error as Map;
      final data = map['data'];
      if (data is Map) {
        type = data['name']?.toString();
        message = data['message']?.toString();
      }
      message ??= map['message']?.toString();
    }
    final cleanMessage = message?.trim();

    if (type != null && type.contains('AccessError')) {
      return "You don't have permission to record attendance. Ask your "
          "administrator to give your user the Attendance \"Own attendances\" "
          'access right.';
    }

    // A model that doesn't exist: Odoo answers 404 / KeyError on the model
    // name. Matched on the model, not on the module's name.
    final missingModel =
        raw.contains("KeyError: 'hr.attendance'") ||
        raw.contains("KeyError: 'hr.employee'") ||
        (raw.contains('404') && raw.contains('Not Found'));
    if (missingModel) {
      return 'HR Attendance module is not installed on the server.';
    }

    if (type != null &&
        (type.contains('ValidationError') || type.contains('UserError')) &&
        cleanMessage != null &&
        cleanMessage.isNotEmpty) {
      // Odoo's own wording, e.g. "Cannot create new attendance record for X,
      // the employee was already checked in on ...".
      return cleanMessage;
    }

    return cleanMessage != null &&
            cleanMessage.isNotEmpty &&
            cleanMessage.length <= 200
        ? cleanMessage
        : 'Something went wrong. Please try again.';
  }
}
