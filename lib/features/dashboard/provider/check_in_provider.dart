import 'package:flutter/material.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import '../services/check_in_service.dart';

enum CheckInStatus { checkedIn, checkedOut }

class CheckInProvider extends ChangeNotifier {
  final CheckInService _service;

  CheckInProvider({CheckInService? service})
    : _service = service ?? CheckInService();

  CheckInStatus _status = CheckInStatus.checkedOut;
  DateTime? _checkInTime;
  int? _attendanceId;

  /// False when the server has no `hr_attendance` (e.g. Odoo 20 Field
  /// Service): the dashboard then hides the check-in card entirely.
  bool _isAvailable = true;
  bool get isAvailable => _isAvailable;

  bool _isInitialized = false;

  /// true after first successful fetch
  bool _isInitializing = false;

  /// true only during the very first load
  bool _isRefreshing = false;

  /// true during pull-to-refresh reload
  bool _isLoading = false;

  /// true during check-in / check-out action
  String? _error;

  bool get isCheckedIn => _status == CheckInStatus.checkedIn;
  bool get isInitialized => _isInitialized;
  bool get isInitializing => _isInitializing;
  bool get isRefreshing => _isRefreshing;
  bool get isLoading => _isLoading;
  String? get error => _error;
  DateTime? get checkInTime => _checkInTime;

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
    _isAvailable = true;
    _isInitialized = false;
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
      _isInitialized = true;
    } catch (e, st) {
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  /// Pull-to-refresh — shows shimmer, replaces data when done.
  Future<void> refresh() async {
    if (_isRefreshing || _isLoading) return;
    _isRefreshing = true;
    _error = null;
    notifyListeners();

    try {
      _isAvailable = await _service.isAttendanceInstalled();
      if (_isAvailable) {
        final status = await _service.fetchCurrentStatus();
        _applyStatus(status);
      }
    } catch (e, st) {
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  void _applyStatus(AttendanceStatus status) {
    _status = status.isCheckedIn
        ? CheckInStatus.checkedIn
        : CheckInStatus.checkedOut;
    _checkInTime = status.checkInTime;
    _attendanceId = status.attendanceId;
  }

  /// Toggle check-in / check-out.
  Future<void> toggle() async {
    if (_isLoading || _isInitializing || _isRefreshing) return;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      if (_status == CheckInStatus.checkedOut) {
        final result = await _service.checkIn();
        _status = CheckInStatus.checkedIn;
        _checkInTime = result.checkInTime;
        _attendanceId = result.attendanceId;
      } else {
        if (_attendanceId == null) {
          final current = await _service.fetchCurrentStatus();
          _attendanceId = current.attendanceId;
        }
        if (_attendanceId == null) {
          throw Exception(
            'Could not find open attendance record to check out.',
          );
        }
        await _service.checkOut(_attendanceId!);
        _status = CheckInStatus.checkedOut;
        _checkInTime = null;
        _attendanceId = null;
      }
    } catch (e, st) {
      _error = _friendlyError(e);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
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
    if (error is OdooSessionExpiredException) {
      return 'Session expired. Please log in again.';
    }
    if (error is Exception && raw.startsWith('Exception: ')) {
      /// Our own messages (e.g. "No employee record linked ...").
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

    /// A model that doesn't exist: Odoo answers 404 / KeyError on the model
    /// name. Matched on the model, not on the module's name.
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
      /// Odoo's own wording, e.g. "Cannot create new attendance record for X,
      /// the employee was already checked in on ...".
      return cleanMessage;
    }

    if (raw.contains('Session') || raw.contains('401') || raw.contains('403')) {
      return 'Session expired. Please log in again.';
    }
    return cleanMessage != null &&
            cleanMessage.isNotEmpty &&
            cleanMessage.length <= 200
        ? cleanMessage
        : 'Something went wrong. Please try again.';
  }
}
