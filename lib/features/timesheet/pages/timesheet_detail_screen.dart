import 'package:mobo_feild_service/shared/widgets/pinned_action_bar.dart';
import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/pickers/duration_picker_sheet.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/dialogs/confirm_discard_dialog.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../shared/widgets/forms/voice_note_field.dart';
import '../model/timesheet_entry_model.dart';
import '../services/timesheet_list_service.dart';

/// Actions available in the app bar overflow menu.
enum _DetailAction { edit, delete }

/// The editable values of the form, as comparable values: whole minutes (the
/// duration picker's precision), the trimmed note, and the day.
typedef _FormValues = ({int minutes, String description, DateTime day});

/// Shows one [TimesheetEntry] read-only, with an edit mode (hours, date,
/// description) and a delete action.
///
/// Pops with `true` when the entry was saved or deleted so the list can refresh.
class TimesheetDetailScreen extends StatefulWidget {
  /// The entry to display.
  final TimesheetEntry entry;

  const TimesheetDetailScreen({super.key, required this.entry});

  /// Returns true if the list should be refreshed (saved or deleted).
  ///
  /// Opens the screen for [entry]; see the returned flag in the class docs.
  static Future<bool> push(BuildContext context, TimesheetEntry entry) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => TimesheetDetailScreen(entry: entry),
      ),
    );
    return result ?? false;
  }
  @override
  State<TimesheetDetailScreen> createState() => _TimesheetDetailScreenState();
}

/// State for [TimesheetDetailScreen]: view / edit mode, speech input, save and
/// delete.
class _TimesheetDetailScreenState extends State<TimesheetDetailScreen> {
  /// Service used to update and delete the entry.
  final _service = TimesheetListService();
  /// Holds the duration as decimal hours while editing; set via the duration picker.
  final _hoursCtrl = TextEditingController();
  /// Controller for the description text.
  final _descCtrl = TextEditingController();
  /// Speech recognizer used for voice dictation of the description.
  final _stt = stt.SpeechToText();

  /// Whether the form is in edit mode (otherwise read-only).
  bool _editing = false;
  /// Whether a save request is in flight.
  bool _saving = false;
  /// Whether a delete request is in flight.
  bool _deleting = false;
  /// Whether voice dictation is active.
  bool _isListening = false;
  /// Whether speech recognition initialised successfully on this device.
  bool _speechAvailable = false;
  /// Description text present when dictation started; recognised words are
  /// appended to it.
  String _textBeforeSpeech = '';
  /// Date shown / being edited.
  late DateTime _date;

  /// Holds the current live values (updated on save)
  late TimesheetEntry _entry;

  /// Copies the entry into the form, listens to the hours field and prepares
  /// speech recognition.
  @override
  void initState() {
    super.initState();
    _entry = widget.entry;
    _resetFields();
    _hoursCtrl.addListener(_rebuild);
    _initSpeech();
  }

  /// Rebuilds so the displayed duration and save state follow the hours field.
  void _rebuild() => setState(() {});

  /// Fills the form from [_entry] and records that state as the baseline for
  /// change detection. Also used to discard edits.
  void _resetFields() {
    _hoursCtrl.text = _editHoursText(_entry.hours);
    _descCtrl.text = _entry.description;
    _date = DateTime.tryParse(_entry.date) ?? DateTime.now();
    // The form as it opens: what "no changes" means from here on.
    _initial = _formValues();
  }

  /// What the form showed once it was filled in from the entry.
  late _FormValues _initial;

  /// Snapshot of the form's current values, comparable with [_initial].
  _FormValues _formValues() => (
    minutes: ((double.tryParse(_hoursCtrl.text.trim()) ?? 0.0) * 60).round(),
    description: _descCtrl.text.trim(),
    day: DateTime(_date.year, _date.month, _date.day),
  );

  /// Formats the currently-picked hours (still stored as decimal text in
  /// [_hoursCtrl] for [_save]) the same "Xh Ym" way as [TimesheetEntry
  /// .formattedHours], so the picker's live preview matches view mode.
  String get _liveFormattedHours {
    final hours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final totalMinutes = (hours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  /// Prefills the Hours field with enough precision to round-trip exactly
  /// back to the same minute-rounded duration shown in view mode.
  ///
  /// The old `toStringAsFixed(2)` truncated to 2 decimal places, which is
  /// too coarse for small durations — e.g. 5 minutes is 0.08333h, but
  /// truncating to "0.08" (4.8 real minutes) and resaving it unedited
  /// silently corrupted the stored value. Rounding to the nearest minute
  /// first and formatting with 4 decimals preserves it exactly while still
  /// trimming to a clean display for round numbers.
  static String _editHoursText(double hours) {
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

  /// Initialises speech recognition and resets the listening flag when it
  /// ends or fails.
  Future<void> _initSpeech() async {
    _speechAvailable = await _stt.initialize(
      onError: (_) => setState(() => _isListening = false),
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') setState(() => _isListening = false);
      },
    );
  }

  /// Stops speech recognition and releases the controllers.
  @override
  void dispose() {
    _stt.stop();
    _hoursCtrl.removeListener(_rebuild);
    _hoursCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  /// Whether the duration is at least one minute.
  bool get _canSave {
    final h = double.tryParse(_hoursCtrl.text.trim()) ?? 0;
    // Minimum 1 minute — anything smaller isn't a meaningful timesheet entry.
    return h >= 1 / 60;
  }

  /// Only meaningful while [_editing] — view mode has nothing to lose.
  ///
  /// Measured against the form as it opened ([_initial]), not against the
  /// entry: the form shows the entry differently from how it is stored. The
  /// hours are rounded to the minute (a timer entry such as 1h 7m 23s is
  /// 1.1231 h), the note is trimmed, and an entry with no usable date shows
  /// today. Compared with the stored entry, any of those counted as "changed"
  /// and asked to discard edits nobody had made.
  bool get _hasChanges => _editing && _formValues() != _initial;

  /// Leaves the screen, asking for confirmation first when there are unsaved
  /// edits.
  Future<void> _maybeLeave() async {
    if (!_hasChanges) {
      Navigator.pop(context);
      return;
    }
    final discard = await ConfirmDiscardDialog.show(context);
    if (discard == true && mounted) Navigator.pop(context);
  }

  /// Opens a themed date picker limited to dates up to today and stores the choice.
  Future<void> _pickDate() async {
    final today = DateTime.now();
    final lastDate = DateTime(today.year, today.month, today.day);
    final initialDate = _date.isAfter(lastDate) ? lastDate : _date;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: DateTime(2020),
      lastDate: lastDate,
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(
            primary: primaryColor,
            onPrimary: Colors.white,
            onSurface: Theme.of(ctx).brightness == Brightness.dark
                ? Colors.white
                : Colors.black87,
          ),
          datePickerTheme: DatePickerThemeData(
            backgroundColor: Theme.of(ctx).brightness == Brightness.dark
                ? AppColors.cardDark
                : Colors.white,
            headerBackgroundColor: primaryColor,
            headerForegroundColor: Colors.white,
            dayOverlayColor:
                WidgetStateProperty.all(primaryColor.withValues(alpha: 0.12)),
            todayForegroundColor:
                WidgetStateProperty.all(primaryColor),
            todayBackgroundColor:
                WidgetStateProperty.all(Colors.transparent),
            todayBorder: const BorderSide(color: primaryColor, width: 1),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16)),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: primaryColor),
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _date = picked);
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
      setState(() => _hoursCtrl.text = _editHoursText(hours));
    }
  }

  /// Starts or stops voice dictation.
  ///
  /// Recognised words are appended to the text that was in the description when
  /// dictation started and the caret is kept at the end.
  Future<void> _toggleListening() async {
    if (!_speechAvailable) return;
    if (_isListening) {
      await _stt.stop();
      setState(() => _isListening = false);
    } else {
      _textBeforeSpeech = _descCtrl.text;
      setState(() => _isListening = true);
      await _stt.listen(
        onResult: (r) {
          final words = r.recognizedWords;
          if (words.isNotEmpty) {
            _descCtrl.text = _textBeforeSpeech.isEmpty ? words : '$_textBeforeSpeech $words';
            _descCtrl.selection =
                TextSelection.fromPosition(TextPosition(offset: _descCtrl.text.length));
            if (r.finalResult) _textBeforeSpeech = _descCtrl.text;
          }
        },
        listenOptions: stt.SpeechListenOptions(
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
          localeId: 'en_US',
        ),
      );
    }
  }

  /// Writes the edited hours, date and description to Odoo.
  ///
  /// On success the local entry is rebuilt with the new values and the screen
  /// closes with `true`; on failure an error snackbar is shown and edit mode stays.
  Future<void> _save() async {
    if (!_canSave || _saving) return;
    setState(() => _saving = true);
    final hours = double.parse(_hoursCtrl.text.trim());
    final ok = await _service.updateEntry(
      id: _entry.id,
      hours: hours,
      date: _date,
      description: _descCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      // Rebuild local entry with updated values
      String pad(int n) => n.toString().padLeft(2, '0');
      _entry = TimesheetEntry(
        id: _entry.id,
        taskName: _entry.taskName,
        projectName: _entry.projectName,
        taskId: _entry.taskId,
        projectId: _entry.projectId,
        shiftName: _entry.shiftName,
        hours: hours,
        date: '${_date.year}-${pad(_date.month)}-${pad(_date.day)}',
        description: _descCtrl.text.trim(),
      );
      setState(() => _editing = false);
      CustomSnackbar.showSuccess(context, 'Timesheet updated successfully.');
      Navigator.of(context).pop(true);
    } else {
      CustomSnackbar.showError(context, 'Failed to save. Please try again.');
    }
  }

  /// Asks for confirmation, then deletes the entry and closes the screen with
  /// `true`; shows an error snackbar if the deletion fails.
  Future<void> _confirmDelete() async {
    final confirm = await CommonDialog.confirm(
      context,
      title: 'Delete Timesheet',
      message:
          'This entry will be permanently deleted. This action cannot be undone.',
      confirmText: 'Delete',
      cancelText: 'Cancel',
      destructive: true,
      centered: true,
    );
    if (confirm != true || !mounted) return;
    setState(() => _deleting = true);
    final ok = await _service.deleteEntry(_entry.id);
    if (!mounted) return;
    setState(() => _deleting = false);
    if (ok) {
      CustomSnackbar.showSuccess(context, 'Timesheet deleted.');
      Navigator.of(context).pop(true);
    } else {
      CustomSnackbar.showError(context, 'Failed to delete. Please try again.');
    }
  }

  /// Builds a titled white section card containing [children].
  Widget _card({required bool isDark, required String title, required List<Widget> children}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 2))
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                  letterSpacing: 0.2)),
          const SizedBox(height: 12),
          Divider(
              height: 1,
              thickness: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.05)),
          const SizedBox(height: 16),
          ...children,
        ],
      ),
    );
  }

  /// Wraps [child] with a small [label] above it.
  Widget _labeled(bool isDark, String label, Widget child) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: isDark ? Colors.white60 : Colors.black54)),
          const SizedBox(height: 6),
          child,
        ],
      );

  /// Filled, rounded decoration shared by the read-only and tappable fields.
  BoxDecoration _fieldDeco(bool isDark) => BoxDecoration(
        color: isDark ? AppColors.inputFillDark : AppColors.inputFillLight,
        borderRadius: BorderRadius.circular(10),
      );

  /// Builds a read-only field showing [value] (or a dash when empty) with the icon
  /// returned by [icon] for the given size and colour.
  Widget _readField(
      bool isDark, Widget Function(double size, Color color) icon, String value) {
    return Container(
      decoration: _fieldDeco(isDark),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Row(
        children: [
          icon(17, isDark ? Colors.white38 : Colors.black38),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              style: TextStyle(
                  fontSize: 14, color: isDark ? Colors.white : Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  /// Builds the cards for project, time and date, and description. App bar
  /// actions switch between Cancel (editing), a loader (deleting) and edit / menu
  /// buttons; a pinned Save button appears in edit mode.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? Colors.grey[900]! : const Color(0xFFF3F3F3);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black87,
          ),
          onPressed: _maybeLeave,
        ),
        title: Text(   _editing ? 'Edit Timesheet' : 'Timesheet Detail',
            style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87)),
        actions: [
          if (_editing) ...[
            TextButton(
              onPressed: () {
                _resetFields();
                setState(() => _editing = false);
              },
              child: Text('Cancel',
                  style: TextStyle(
                      color: isDark ? Colors.white54 : Colors.black45)),
            ),
            const SizedBox(width: 4),
          ] else if (_deleting) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: SizedBox(
                  width: 18,
                  height: 18,
                  child: MoboLoader(color: Colors.redAccent)),
            ),
          ] else ...[
            IconButton(
              padding: EdgeInsets.zero,
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedPencilEdit02,
                color: isDark ? Colors.white54 : Colors.black54,
              ),
              onPressed: () => setState(() => _editing = true),
            ),
            PopupMenuButton<_DetailAction>(
              icon: Icon(Icons.more_vert_rounded,
                  size: 22,
                  color: isDark ? Colors.white70 : Colors.black54),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              color: isDark ? AppColors.cardDark : Colors.white,
              onSelected: (_) => _confirmDelete(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _DetailAction.delete,
                  child: Row(
                    children: [
                      const HugeIcon(
                        icon: HugeIcons.strokeRoundedDelete02,
                        size: 20,
                        color: AppColors.statusRed,
                      ),
                      const SizedBox(width: 12),
                      const Text('Delete',
                          style: TextStyle(
                              fontSize: 14, color: AppColors.statusRed)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
      body: SafeArea(top: false, child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              children: [
                _card(
                  isDark: isDark,
                  title: 'Project Details',
                  children: [
                    _labeled(isDark, 'Project',
                        _readField(
                            isDark,
                            (size, color) => Icon(Icons.folder_outlined,
                                size: size, color: color),
                            _entry.projectName)),
                    const SizedBox(height: 16),
                    _labeled(isDark, 'Task',
                        _readField(
                            isDark,
                            (size, color) => Icon(Icons.task_alt_rounded,
                                size: size, color: color),
                            _entry.taskName)),
                    // Odoo 20: the shift the time was logged on.
                    if (_entry.shiftName.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _labeled(isDark, 'Shift',
                          _readField(
                              isDark,
                              (size, color) => Icon(Icons.event_note_outlined,
                                  size: size, color: color),
                              _entry.shiftName)),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
                _card(
                  isDark: isDark,
                  title: 'Time & Date',
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Hours
                        Expanded(
                          child: _labeled(
                            isDark,
                            'Hours',
                            _editing
                                ? GestureDetector(
                                    onTap: _pickHours,
                                    child: Container(
                                      decoration: _fieldDeco(isDark),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 13),
                                      child: Row(
                                        children: [
                                          Icon(Icons.access_time_rounded,
                                              size: 16,
                                              color: isDark
                                                  ? Colors.white38
                                                  : Colors.black38),
                                          const SizedBox(width: 8),
                                          Text(_liveFormattedHours,
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black87)),
                                        ],
                                      ),
                                    ),
                                  )
                                : _readField(
                                    isDark,
                                    (size, color) => Icon(
                                        Icons.access_time_rounded,
                                        size: size,
                                        color: color),
                                    _entry.formattedHours),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // Date
                        Expanded(
                          child: _labeled(
                            isDark,
                            'Date',
                            _editing
                                ? GestureDetector(
                                    onTap: _pickDate,
                                    child: Container(
                                      decoration: _fieldDeco(isDark),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 13),
                                      child: Row(
                                        children: [
                                          HugeIcon(
                                              icon: HugeIcons
                                                  .strokeRoundedCalendar03,
                                              size: 16,
                                              color: isDark
                                                  ? Colors.white38
                                                  : Colors.black38),
                                          const SizedBox(width: 8),
                                          Text(_formatDate(_date),
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black87)),
                                        ],
                                      ),
                                    ),
                                  )
                                : _readField(
                                    isDark,
                                    (size, color) => HugeIcon(
                                        icon: HugeIcons
                                            .strokeRoundedCalendar03,
                                        size: size,
                                        color: color),
                                    _formatDate(
                                        DateTime.tryParse(_entry.date) ??
                                            DateTime.now())),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _card(
                  isDark: isDark,
                  title: 'Description',
                  children: [
                    _labeled(
                      isDark,
                      'What did you work on?',
                      _editing
                          ? VoiceNoteField(
                              controller: _descCtrl,
                              isListening: _isListening,
                              onToggleListening: _toggleListening,
                              isDark: isDark,
                            )
                          : Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(minHeight: 80),
                              padding: const EdgeInsets.all(14),
                              decoration: _fieldDeco(isDark),
                              child: Text(
                                _entry.description.isEmpty
                                    ? '—'
                                    : _entry.description,
                                style: TextStyle(
                                    fontSize: 14,
                                    color: _entry.description.isEmpty
                                        ? (isDark
                                            ? Colors.white38
                                            : Colors.black38)
                                        : (isDark
                                            ? Colors.white
                                            : Colors.black87)),
                              ),
                            ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),
              ],
            ),
          ),
          if (_editing)
            PinnedActionBar(
              child: _SaveButton(
                  enabled: _canSave, saving: _saving, onTap: _save),
            ),
        ],
      )),
      ),
    );
  }

  /// Formats [d] as e.g. `Feb 3, 2025`.
  String _formatDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }
}
/// Primary "Save Changes" button; greyed out unless [enabled] and showing a
/// loader while [saving].
class _SaveButton extends StatelessWidget {
  final bool enabled;
  final bool saving;
  final VoidCallback onTap;

  const _SaveButton(
      {required this.enabled, required this.saving, required this.onTap});

  /// Builds the animated button.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      height: 48,
      decoration: BoxDecoration(
        color: enabled ? primaryColor : (isDark ? Colors.grey[700]! : const Color(0xFFBDBDBD)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled && !saving ? onTap : null,
          borderRadius: BorderRadius.circular(12),
          child: Center(
            child: saving
                ? const ButtonLoading(label: 'Saving...')
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.save_outlined,
                          size: 18,
                          color: Colors.white),
                      const SizedBox(width: 8),
                      Text('Save Changes',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.white)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
