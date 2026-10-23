import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../../shared/widgets/sheets/task_form_sheet_shell.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_date_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_form_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_selector_field.dart';
import 'package:shimmer/shimmer.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/duration_picker_sheet.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/employee_typeahead_field.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';

import '../../../../core/services/odoo_session_manager.dart';
import '../../../../core/services/timesheet_availability_service.dart';
import '../../../dashboard/services/timesheet_service.dart';
import '../../model/task_model.dart';
import '../../services/task_service.dart';
import 'shimmer_bone.dart';
import 'task_section_widgets.dart';

// ── helpers ──────────────────────────────────────────────────────────────────

String _fmtDate(dynamic v) {
  if (v == null || v == false) return '';
  final s = v.toString();
  if (s.length < 10) return s;
  final parts = s.substring(0, 10).split('-');
  if (parts.length < 3) return s.substring(0, 10);
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final m = int.tryParse(parts[1]) ?? 0;
  final d = int.tryParse(parts[2]) ?? 0;
  return '${months[(m - 1).clamp(0, 11)]} $d, ${parts[0]}';
}

String _fmtDuration(dynamic v) {
  final h = (v is num) ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0.0;
  final totalMinutes = (h * 60).round();
  final hrs  = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (hrs == 0) return '${mins}m';
  if (mins == 0) return '${hrs}h';
  return '${hrs}h ${mins}m';
}

/// Prefills an hours text field with enough precision to round-trip exactly
/// back to the same minute-rounded duration shown elsewhere (e.g.
/// [_fmtDuration]). Truncating to 2 decimal places is too coarse for small
/// durations — 5 minutes is 0.08333h, and formatting that as "0.08" (4.8
/// real minutes) silently corrupts the stored value if resaved unedited.
String _editHoursText(double hours) {
  final totalMinutes = (hours * 60).round();
  final preciseHours = totalMinutes / 60.0;
  if (preciseHours == preciseHours.truncate()) {
    return preciseHours.toInt().toString();
  }
  var text = preciseHours.toStringAsFixed(4);
  while (text.endsWith('0')) {
    text = text.substring(0, text.length - 1);
  }
  if (text.endsWith('.')) text = text.substring(0, text.length - 1);
  return text;
}

String _userName(dynamic v) {
  if (v is List && v.length >= 2) return v[1].toString();
  return '';
}

String _isoDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// ── main widget ───────────────────────────────────────────────────────────────

class TimesheetContent extends StatefulWidget {
  final TaskModel task;
  final bool isDark;
  /// Called after a timesheet entry is added, edited, or deleted — lets the
  /// parent (`TaskDetailScreen`) re-fetch the task itself, since
  /// `effective_hours`/`remaining_hours` are computed server-side from the
  /// task's timesheet lines and only live on the task record, not on this
  /// widget's own local `_entries` list. Returns a `Future` (rather than
  /// being a plain `VoidCallback`) so [_onEntryChanged] can run it
  /// concurrently with this tab's own reload instead of only starting it
  /// once the line list has already finished refreshing.
  final Future<void> Function()? onChanged;
  const TimesheetContent({
    super.key,
    required this.task,
    required this.isDark,
    this.onChanged,
  });

  @override
  State<TimesheetContent> createState() => _TimesheetContentState();
}

class _TimesheetContentState extends State<TimesheetContent> {
  final _svc = TaskService();
  List<Map<String, dynamic>>? _entries;
  bool _loading = true;
  final ScrollController _horizontalController = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _horizontalController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final data = await _svc.fetchTimesheets(widget.task.id);
    if (mounted) setState(() { _entries = data; _loading = false; });
  }

  void _showAddSheet() {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TimesheetFormSheet(
        isDark: widget.isDark,
        taskId: widget.task.id,
        onSaved: _onEntryChanged,
      ),
    );
  }

  void _showEditSheet(Map<String, dynamic> entry) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TimesheetFormSheet(
        isDark: widget.isDark,
        taskId: widget.task.id,
        existing: entry,
        onSaved: _onEntryChanged,
      ),
    );
  }

  /// Reloads this tab's own line list and lets the parent re-sync the
  /// task's own computed hour fields, run concurrently rather than one
  /// after the other. Unlike [_load], the shimmer here is kept up for
  /// *both* — `_loading` only flips back off once the parent's
  /// Effective/Remaining Hours refresh has also landed, so the shimmer
  /// disappearing always means every number on screen is already correct,
  /// instead of the table settling first and the hours band visibly
  /// catching up a beat later.
  Future<void> _onEntryChanged() async {
    setState(() => _loading = true);
    final results = await Future.wait<Object?>([
      _svc.fetchTimesheets(widget.task.id),
      if (widget.onChanged != null) widget.onChanged!(),
    ]);
    if (!mounted) return;
    setState(() {
      _entries = results[0] as List<Map<String, dynamic>>?;
      _loading = false;
    });
  }

  Future<void> _delete(Map<String, dynamic> entry) async {
    final confirm = await CommonDialog.confirm(
      context,
      title: 'Delete Entry',
      message: 'Are you sure you want to delete this timesheet entry?',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
      icon: HugeIcons.strokeRoundedDelete02,
    );
    if (confirm != true || !mounted) return;

    final err = await _svc.deleteTimesheet((entry['id'] as num).toInt());
    if (!mounted) return;
    if (err == null) {
      CustomSnackbar.showSuccess(context, 'Timesheet entry deleted');
      _onEntryChanged();
    } else {
      CustomSnackbar.showError(context, err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;

    if (_loading) return _TimesheetShimmer(isDark: isDark);

    final entries = _entries ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TaskAddHeader(
          title: 'Timesheet',
          itemCount: entries.length,
          addLabel: 'Add Timesheet',
          onAdd: _showAddSheet,
          isDark: isDark,
          showAddButton: widget.task.displayTimesheetTimer,
        ),

        // ── Empty state ──────────────────────────────────────────────────────
        if (entries.isEmpty)
          TaskEmptyCard(
            icon: HugeIcons.strokeRoundedClock01,
            title: widget.task.displayTimesheetTimer
                ? 'No Timesheet Entries'
                : 'Timesheets Not Available',
            subtitle: widget.task.displayTimesheetTimer
                ? 'No timesheet entries have been logged for this task.'
                : TimesheetAvailabilityService.unavailableMessage,
            isDark: isDark,
          )

        // ── Table ────────────────────────────────────────────────────────────
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Theme(
              data: Theme.of(context).copyWith(
                scrollbarTheme: ScrollbarThemeData(
                  thumbVisibility: WidgetStateProperty.all(true),
                  trackVisibility: WidgetStateProperty.all(true),
                  thickness: WidgetStateProperty.all(6),
                  radius: const Radius.circular(5),
                  thumbColor: WidgetStateProperty.all(
                      isDark ? Colors.grey[600] : Colors.grey[400]),
                  trackColor: WidgetStateProperty.all(
                      isDark ? Colors.grey[800] : Colors.grey[100]),
                  trackBorderColor: WidgetStateProperty.all(
                      isDark ? Colors.grey[700] : Colors.grey[100]),
                  interactive: true,
                  crossAxisMargin: 4,
                  mainAxisMargin: 8,
                ),
              ),
              child: SingleChildScrollView(
                controller: _horizontalController,
                scrollDirection: Axis.horizontal,
                child: Container(
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.cardDark : Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: [
                      BoxShadow(
                        color: isDark
                            ? Colors.black26
                            : Colors.grey.withValues(alpha: 0.1),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
                        width: 1,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Table(
                      border: TableBorder(
                        horizontalInside: BorderSide(
                          color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
                          width: 1,
                        ),
                      ),
                      columnWidths: const {
                        0: FixedColumnWidth(46),
                        1: FixedColumnWidth(150),
                        2: FixedColumnWidth(110),
                        3: FixedColumnWidth(180),
                        4: FixedColumnWidth(90),
                        5: FixedColumnWidth(80),
                      },
                      children: [
                        // header row
                        TableRow(
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF3A3A3A)
                                : const Color(0xFFF8F9FA),
                          ),
                          children: [
                            _headerCell('#', isDark),
                            _headerCell('Employee', isDark),
                            _headerCell('Date', isDark),
                            _headerCell('Description', isDark),
                            _headerCell('Duration', isDark),
                            _headerCell('Action', isDark),
                          ],
                        ),

                        // data rows
                        ...entries.asMap().entries.map((e) {
                          final index = e.key;
                          final line  = e.value;
                          final user  = _userName(line['user_id']);
                          final date  = _fmtDate(line['date']);
                          final desc  = line['name']?.toString() ?? '';
                          final descDisplay = (desc.isEmpty || desc == '/') ? '—' : desc;
                          final dur   = _fmtDuration(line['unit_amount']);

                          return TableRow(
                            children: [
                              _dataCell('${index + 1}.', isDark),
                              _dataCell(user.isNotEmpty ? user : '—', isDark),
                              _dataCell(date.isNotEmpty ? date : '—', isDark),
                              _dataCell(descDisplay, isDark),
                              // duration pill
                              TableCell(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: primaryColor.withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: Text(
                                      dur,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: primaryColor,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                                ),
                              ),
                              // action buttons
                              TableCell(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 10),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _ActionBtn(
                                        icon: Icons.edit_outlined,
                                        color: isDark
                                            ? Colors.white54
                                            : Colors.black45,
                                        onTap: () => _showEditSheet(line),
                                      ),
                                      const SizedBox(width: 4),
                                      _ActionBtn(
                                        icon: Icons.delete_outline,
                                        color: Colors.red,
                                        onTap: () => _delete(line),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  TableCell _headerCell(String text, bool isDark) => TableCell(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.grey[800],
            ),
          ),
        ),
      );

  TableCell _dataCell(String text, bool isDark, {Color? color}) => TableCell(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: color ?? (isDark ? Colors.grey[300] : Colors.grey[700]),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
}

// ── small icon action button ──────────────────────────────────────────────────

class _ActionBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _ActionBtn({required this.icon, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(icon, size: 18, color: color),
      ),
    );
  }
}

// ── add / edit bottom sheet ───────────────────────────────────────────────────

class _TimesheetFormSheet extends StatefulWidget {
  final bool isDark;
  final int taskId;
  final Map<String, dynamic>? existing;
  final VoidCallback onSaved;

  const _TimesheetFormSheet({
    required this.isDark,
    required this.taskId,
    this.existing,
    required this.onSaved,
  });

  @override
  State<_TimesheetFormSheet> createState() => _TimesheetFormSheetState();
}

class _TimesheetFormSheetState extends State<_TimesheetFormSheet> {
  final _svc       = TaskService();
  final _descCtrl  = TextEditingController();
  final _hoursCtrl = TextEditingController();
  DateTime _date   = DateTime.now();
  bool _saving     = false;

  // inline validation errors (shown after first attempt)
  bool _submitted = false;
  String? _hoursError;
  String? _employeeError;

  // employee picker state
  bool _loadingEmployees = true;
  bool _canSelectEmployee = false;
  List<Map<String, dynamic>> _employees = [];
  int? _selectedEmployeeId;
  String _selectedEmployeeName = '';
  Map<String, dynamic>? _selectedEmployee;
  String _serverUrl = '';
  String _sessionCookie = '';

  bool get _isEdit => widget.existing != null;

  // button active only when hours filled + employee resolved
  bool get _isFormValid {
    final h = double.tryParse(_hoursCtrl.text.trim()) ?? 0;
    final employeeOk = !_canSelectEmployee || _selectedEmployeeId != null;
    return h > 0 && employeeOk && !_loadingEmployees;
  }

  @override
  void initState() {
    super.initState();
    _hoursCtrl.addListener(_rebuild);
    _initEmployee();
    if (_isEdit) {
      final e = widget.existing!;
      final raw = e['name']?.toString() ?? '';
      _descCtrl.text = raw == '/' ? '' : raw;
      final hours = (e['unit_amount'] is num)
          ? (e['unit_amount'] as num).toDouble()
          : double.tryParse(e['unit_amount']?.toString() ?? '') ?? 0.0;
      if (hours > 0) _hoursCtrl.text = _editHoursText(hours);
      final ds = e['date']?.toString() ?? '';
      if (ds.length >= 10) {
        _date = DateTime.tryParse(ds.substring(0, 10)) ?? DateTime.now();
      }
      final empRaw = e['employee_id'];
      if (empRaw is List && empRaw.length >= 2) {
        _selectedEmployeeId = (empRaw[0] as num).toInt();
        _selectedEmployeeName = empRaw[1].toString();
        _selectedEmployee = {'id': _selectedEmployeeId, 'name': _selectedEmployeeName};
      }
    }
  }

  void _rebuild() => setState(() {});

  Future<void> _initEmployee() async {
    // grab session for image URLs
    final session = await OdooSessionManager.getCurrentSession();
    if (!mounted) return;
    if (session != null) {
      _serverUrl     = session.serverUrl.trimRight().replaceAll(RegExp(r'/$'), '');
      _sessionCookie = session.sessionId;
    }

    final canSelect = await _svc.canSelectAnyEmployee();
    if (!mounted) return;
    if (canSelect) {
      // fetch all employees AND the current user's own employee in parallel
      final results = await Future.wait([
        _svc.fetchEmployees(),
        _svc.fetchCurrentEmployee(),
      ]);
      if (!mounted) return;
      final employees = results[0] as List<Map<String, dynamic>>;
      final own       = results[1] as Map<String, dynamic>?;
      setState(() {
        _canSelectEmployee = true;
        _employees = employees;
        _loadingEmployees = false;
        // only default if we are adding (not editing an existing entry)
        if (_selectedEmployeeId == null) {
          if (own != null) {
            _selectedEmployeeId = (own['id'] as num).toInt();
            _selectedEmployeeName = own['name']?.toString() ?? '';
          } else if (employees.isNotEmpty) {
            _selectedEmployeeId = (employees.first['id'] as num).toInt();
            _selectedEmployeeName = employees.first['name']?.toString() ?? '';
          }
        }
        // resolve selected employee map from the loaded list
        if (_selectedEmployeeId != null) {
          try {
            _selectedEmployee = employees.firstWhere(
              (e) => (e['id'] as num).toInt() == _selectedEmployeeId,
            );
          } catch (_) {
            _selectedEmployee = {'id': _selectedEmployeeId, 'name': _selectedEmployeeName};
          }
        }
      });
    } else {
      final own = await _svc.fetchCurrentEmployee();
      if (!mounted) return;
      setState(() {
        _canSelectEmployee = false;
        _loadingEmployees = false;
        if (_selectedEmployeeId == null && own != null) {
          _selectedEmployeeId = (own['id'] as num).toInt();
          _selectedEmployeeName = own['name']?.toString() ?? '';
          _selectedEmployee = own;
        }
      });
    }
  }

  String _empImageUrl(int id) =>
      '$_serverUrl/web/image/hr.employee/$id/image_128';

  Map<String, String> get _imageHeaders =>
      _sessionCookie.isNotEmpty ? {'Cookie': 'session_id=$_sessionCookie'} : {};

  @override
  void dispose() {
    _hoursCtrl.removeListener(_rebuild);
    _descCtrl.dispose();
    _hoursCtrl.dispose();
    super.dispose();
  }

  /// Opens the shared duration picker (no AM/PM, no clock face) — replaces
  /// free-typing a raw decimal like "1.5" with wheels.
  Future<void> _pickHours() async {
    final currentHours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final hours = await DurationPickerSheet.pickHours(
      context,
      initialHours: currentHours,
    );
    if (hours != null) {
      setState(() {
        _hoursCtrl.text = _editHoursText(hours);
        if (_submitted) _hoursError = hours < 1 / 60 ? 'Duration must be at least 1 minute' : null;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _submitted = true);

    // validate hours
    final hoursText = _hoursCtrl.text.trim();
    String? hErr;
    if (hoursText.isEmpty) {
      hErr = 'Duration is required';
    } else {
      final h = double.tryParse(hoursText);
      if (h == null || h < 1 / 60) hErr = 'Duration must be at least 1 minute';
    }

    // validate employee (managers only)
    String? eErr;
    if (_canSelectEmployee && _selectedEmployeeId == null) {
      eErr = 'Please select an employee';
    }

    setState(() {
      _hoursError = hErr;
      _employeeError = eErr;
    });

    if (hErr != null || eErr != null) return;

    setState(() => _saving = true);

    final hours = double.parse(hoursText);
    final String? err;
    if (_isEdit) {
      err = await _svc.updateTimesheet(
        entryId: (widget.existing!['id'] as num).toInt(),
        date: _isoDate(_date),
        description: _descCtrl.text.trim(),
        hours: hours,
        employeeId: _selectedEmployeeId,
      );
    } else {
      err = await _svc.createTimesheet(
        taskId: widget.taskId,
        date: _isoDate(_date),
        description: _descCtrl.text.trim(),
        hours: hours,
        employeeId: _selectedEmployeeId,
      );
    }

    if (!mounted) return;
    setState(() => _saving = false);

    if (err == null) {
      final note = _isEdit ? null : await TimesheetService.noTaskLinkNote();
      if (!mounted) return;
      Navigator.pop(context);
      CustomSnackbar.showSuccess(
        context,
        _isEdit
            ? 'Entry updated'
            : (note == null ? 'Entry added' : 'Entry added. $note'),
      );
      widget.onSaved();
    } else if (!_isEdit && TaskService.lastCreateTimesheetErrorIsInfo) {
      CustomSnackbar.showInfo(context, err);
    } else {
      CustomSnackbar.showError(context, err);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark      = widget.isDark;
    final fillBg      = isDark ? AppColors.inputFillDark : const Color(0xFFF8F9FA);
    final borderColor = isDark ? Colors.white24 : Colors.grey.shade300;
    final errorColor  = AppColors.statusRed;

    return TaskFormSheetShell(
      isDark: isDark,
      title: _isEdit ? 'Edit Timesheet Entry' : 'Add Timesheet Entry',
      titleColor: isDark ? Colors.white : Colors.black,
      closeIconColor: isDark ? Colors.white60 : Colors.black54,
      topPadding: 14,
      child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Employee ────────────────────────────────────────────────
                Text.rich(
                  TextSpan(
                    text: 'Employee',
                    style: GoogleFonts.manrope(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: isDark ? Colors.white70 : const Color(0xFF7F7F7F),
                    ),
                    children: const [
                      TextSpan(
                        text: ' *',
                        style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                if (_loadingEmployees)
                  Container(
                    height: 46,
                    decoration: BoxDecoration(
                      color: fillBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: borderColor),
                    ),
                    child: Center(
                      child: SizedBox(
                        width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: primaryColor),
                      ),
                    ),
                  )
                else if (_canSelectEmployee)
                  // manager: type-to-search field (no separate popup search box)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      EmployeeTypeaheadField(
                        employees: _employees,
                        selectedEmployee: _selectedEmployee,
                        imageUrlBuilder: _empImageUrl,
                        imageHeaders: _imageHeaders,
                        isDark: isDark,
                        hintText: 'Select employee',
                        onChanged: (emp) {
                          setState(() {
                            _selectedEmployee     = emp;
                            _selectedEmployeeId   = emp != null ? (emp['id'] as num).toInt() : null;
                            _selectedEmployeeName = emp?['name']?.toString() ?? '';
                            _employeeError        = null;
                          });
                        },
                      ),
                      if (_employeeError != null) ...[
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Text(_employeeError!,
                              style: TextStyle(fontSize: 11, color: errorColor)),
                        ),
                      ],
                    ],
                  )
                else
                  // regular user: read-only, fixed to their own account —
                  // styled to match MoboDateField's icon + text + trailing
                  // icon layout instead of a bare, undecorated text box.
                  Container(
                    height: 50,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: AppColors.inputFill(isDark),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedUser,
                          size: 20,
                          color: isDark ? Colors.grey[400]! : Colors.grey[600]!,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _selectedEmployeeName.isNotEmpty
                                ? _selectedEmployeeName
                                : 'No employee linked to your account',
                            style: GoogleFonts.manrope(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: _selectedEmployeeName.isNotEmpty
                                  ? (isDark ? Colors.white : Colors.black87)
                                  : (isDark ? Colors.white38 : Colors.black38),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        HugeIcon(
                          icon: HugeIcons.strokeRoundedLock,
                          size: 18,
                          color: isDark ? Colors.grey[500]! : Colors.grey[400]!,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 14),

                // ── Date ────────────────────────────────────────────────────
                MoboDateField(
                  label: 'Date',
                  value: _date,
                  onChanged: (date) {
                    if (date != null) setState(() => _date = date);
                  },
                  isDark: isDark,
                ),
                const SizedBox(height: 14),

                // ── Description ─────────────────────────────────────────────
                MoboFormField(
                  label: 'Description',
                  controller: _descCtrl,
                  hintText: 'What did you work on?',
                  isDark: isDark,
                  maxLines: 3,
                ),
                const SizedBox(height: 14),

                // ── Duration ────────────────────────────────────────────────
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MoboSelectorField(
                      label: 'Duration (hours)',
                      isDark: isDark,
                      isRequired: true,
                      displayValue: _hoursCtrl.text.trim().isEmpty
                          ? null
                          : _fmtDuration(_hoursCtrl.text),
                      hintText: 'Select duration',
                      onTap: _pickHours,
                    ),
                    if (_hoursError != null) ...[
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          _hoursError!,
                          style: TextStyle(fontSize: 11, color: errorColor),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 20),

                // ── Buttons ─────────────────────────────────────────────────
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 52,
                        child: OutlinedButton(
                          onPressed:
                              _saving ? null : () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            foregroundColor:
                                isDark ? Colors.white70 : Colors.black54,
                            side: BorderSide(color: borderColor),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          onPressed: (_isFormValid && !_saving) ? _save : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: primaryColor,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                                AppColors.buttonDisabledBg(isDark),
                            disabledForegroundColor: AppColors.buttonDisabledFg,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                          ),
                          child: _saving
                              ? const SizedBox(
                                  width: 20, height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : Text(
                                  _isEdit ? 'Save Changes' : 'Add Entry',
                                  style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

// ── shimmer ───────────────────────────────────────────────────────────────────

class _TimesheetShimmer extends StatelessWidget {
  final bool isDark;
  const _TimesheetShimmer({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final base      = isDark ? AppColors.shimmerBaseDark : const Color(0xFFE8E8EC);
    final highlight = isDark ? AppColors.shimmerHighDark : AppColors.inputFillLight;
    final divColor  = isDark ? AppColors.elevatedDark : AppColors.dividerLight;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Shimmer.fromColors(
        baseColor: base,
        highlightColor: highlight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: ShimmerBone(
                  width: double.infinity, height: 44, base: base, radius: 10),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  ShimmerBone(width: 30, height: 12, base: base),
                  const SizedBox(width: 8),
                  Expanded(
                      flex: 3,
                      child: ShimmerBone(width: 80, height: 12, base: base)),
                  Expanded(
                      flex: 2,
                      child: ShimmerBone(width: 60, height: 12, base: base)),
                  Expanded(
                      flex: 3,
                      child: ShimmerBone(width: 100, height: 12, base: base)),
                  ShimmerBone(width: 55, height: 12, base: base),
                  const SizedBox(width: 8),
                  ShimmerBone(width: 50, height: 12, base: base),
                ],
              ),
            ),
            Divider(height: 1, color: divColor),
            for (int i = 0; i < 4; i++) ...[
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                child: Row(
                  children: [
                    ShimmerBone(width: 16, height: 13, base: base),
                    const SizedBox(width: 8),
                    Expanded(
                        flex: 3,
                        child:
                            ShimmerBone(width: 70, height: 13, base: base)),
                    Expanded(
                        flex: 2,
                        child:
                            ShimmerBone(width: 55, height: 13, base: base)),
                    Expanded(
                        flex: 3,
                        child:
                            ShimmerBone(width: 90, height: 13, base: base)),
                    ShimmerBone(width: 44, height: 26, base: base, radius: 20),
                    const SizedBox(width: 8),
                    ShimmerBone(width: 48, height: 26, base: base, radius: 6),
                  ],
                ),
              ),
              if (i < 3)
                Divider(
                    height: 1,
                    color: divColor,
                    indent: 16,
                    endIndent: 16),
            ],
          ],
        ),
      ),
    );
  }
}
