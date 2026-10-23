import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../../core/const/app_colors.dart';
import '../../../features/dashboard/model/project_item_model.dart';
import '../../../features/dashboard/provider/timesheet_provider.dart';
import '../../../features/dashboard/services/timesheet_service.dart';
import '../../../shared/widgets/pickers/duration_picker_sheet.dart';
import '../../../shared/widgets/pickers/mobo_typeahead_field.dart';
import '../../../shared/widgets/forms/voice_note_field.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/dialogs/confirm_discard_dialog.dart';
import '../../../shared/widgets/forms/mobo_section_card.dart';
import '../../../shared/widgets/forms/mobo_selector_field.dart';

class AddTimesheetScreen extends StatefulWidget {
  const AddTimesheetScreen({super.key});

  static Future<bool> push(BuildContext context) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const AddTimesheetScreen()),
    );
    return result ?? false;
  }

  @override
  State<AddTimesheetScreen> createState() => _AddTimesheetScreenState();
}

class _AddTimesheetScreenState extends State<AddTimesheetScreen> {
  final _service = TimesheetService();
  final _hoursCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _stt = stt.SpeechToText();

  ProjectItem? _selectedTask;
  DateTime _date = DateTime.now();
  bool _submitting = false;
  bool _isListening = false;
  bool _speechAvailable = false;
  String _textBeforeSpeech = '';

  @override
  void initState() {
    super.initState();
    _hoursCtrl.addListener(_rebuild);
    _descCtrl.addListener(_rebuild);
    _initSpeech();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<TimesheetProvider>().fetchTasks();
    });
  }

  void _rebuild() => setState(() {});

  Future<void> _initSpeech() async {
    _speechAvailable = await _stt.initialize(
      onError: (_) => setState(() => _isListening = false),
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          setState(() => _isListening = false);
        }
      },
    );
  }

  @override
  void dispose() {
    _stt.stop();
    _hoursCtrl.removeListener(_rebuild);
    _descCtrl.removeListener(_rebuild);
    _hoursCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    if (_selectedTask == null) return false;
    final h = double.tryParse(_hoursCtrl.text.trim()) ?? 0;
    // Minimum 1 minute — anything smaller isn't a meaningful timesheet entry.
    if (h < 1 / 60) return false;
    return true;
  }

  bool get _hasChanges =>
      _selectedTask != null ||
      _hoursCtrl.text.trim().isNotEmpty ||
      _descCtrl.text.trim().isNotEmpty;

  Future<void> _maybeLeave() async {
    if (!_hasChanges) {
      Navigator.pop(context);
      return;
    }
    final discard = await ConfirmDiscardDialog.show(context);
    if (discard == true && mounted) Navigator.pop(context);
  }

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

  /// Formats the currently-picked hours the same "Xh Ym" way as
  /// [TimesheetEntry.formattedHours], so the picker's live preview is
  /// consistent with how duration is shown everywhere else.
  String get _liveFormattedHours {
    final hours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final totalMinutes = (hours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  /// Formats picked hours with enough precision to round-trip exactly back
  /// to the same minute-rounded duration (avoids float artifacts like
  /// "1.4999999999999998" for 1h30m and lossy 2-decimal truncation alike).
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
            _descCtrl.text = _textBeforeSpeech.isEmpty
                ? words
                : '$_textBeforeSpeech $words';
            _descCtrl.selection = TextSelection.fromPosition(
              TextPosition(offset: _descCtrl.text.length),
            );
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

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() => _submitting = true);

    final hours = double.parse(_hoursCtrl.text.trim());
    final ok = await _service.logManual(
      taskId: _selectedTask!.id,
      hours: hours,
      date: _date,
      description: _descCtrl.text.trim(),
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (ok) {
      final note = await TimesheetService.noTaskLinkNote();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      CustomSnackbar.show(
        context: context,
        title: 'Timesheet Saved',
        message: note == null
            ? 'Logged ${_hoursCtrl.text.trim()}h for "${_selectedTask!.name}".'
            : 'Logged ${_hoursCtrl.text.trim()}h for "${_selectedTask!.name}". $note',
        type: SnackbarType.success,
      );
    } else {
      final message =
          TimesheetService.lastError ?? 'Failed to save. Please try again.';
      if (TimesheetService.lastErrorIsInfo) {
        CustomSnackbar.showInfo(context, message);
      } else {
        CustomSnackbar.showError(context, message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? AppColors.scaffoldDark : const Color(0xFFF2F3F7);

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
            title: Text('Add Timesheet',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87)),
          ),
      body: SafeArea(top: false, child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              children: [
                MoboSectionCard(
                  isDark: isDark,
                  title: 'Project Details',
                  children: [
                    MoboSelectorField(
                      label: 'Select Project',
                      isDark: isDark,
                      displayValue: _selectedTask?.projectName.isNotEmpty == true
                          ? _selectedTask!.projectName
                          : null,
                      hintText: 'Field Service',
                      onTap: () {},
                      showChevron: false,
                    ),
                    const SizedBox(height: 16),
                    _TaskDropdown(
                      isDark: isDark,
                      selectedTask: _selectedTask,
                      onChanged: (task) => setState(() => _selectedTask = task),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                MoboSectionCard(
                  isDark: isDark,
                  title: 'Time & Date',
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: MoboSelectorField(
                            label: 'Hours',
                            isDark: isDark,
                            isRequired: true,
                            displayValue: (double.tryParse(_hoursCtrl.text.trim()) ?? 0) >= 1 / 60
                                ? _liveFormattedHours
                                : null,
                            hintText: '0h',
                            onTap: _pickHours,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: MoboSelectorField(
                            label: 'Date',
                            isDark: isDark,
                            prefixIcon: HugeIcons.strokeRoundedCalendar03,
                            displayValue: _formatDate(_date),
                            hintText: 'Select date',
                            onTap: _pickDate,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                MoboSectionCard(
                  isDark: isDark,
                  title: 'Description',
                  children: [
                    Text.rich(
                      TextSpan(
                        text: 'What did you work on?',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.2,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    VoiceNoteField(
                      controller: _descCtrl,
                      isListening: _isListening,
                      onToggleListening: _toggleListening,
                      isDark: isDark,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(
              16, 12, 16,
              12 + MediaQuery.of(context).padding.bottom,
            ),
            decoration: BoxDecoration(
              color: bg,
              border: Border(
                top: BorderSide(
                  color: isDark ? Colors.white12 : Colors.black12,
                  width: 0.5,
                ),
              ),
            ),
            child: _LogTimeButton(
              enabled: _canSubmit,
              submitting: _submitting,
              onTap: _submit,
            ),
          ),
        ],
      )),
      ),
    );
  }

  String _formatDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }
}

class _LogTimeButton extends StatelessWidget {
  final bool enabled;
  final bool submitting;
  final VoidCallback onTap;

  const _LogTimeButton({
    required this.enabled,
    required this.submitting,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 52,
        decoration: BoxDecoration(
          color: enabled ? primaryColor : AppColors.buttonDisabledBg(isDark),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled && !submitting ? onTap : null,
            borderRadius: BorderRadius.circular(14),
            child: Center(
              child: submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2.5),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.access_time_rounded,
                          size: 18,
                          color: enabled ? Colors.white : AppColors.buttonDisabledFg,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Log Time',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: enabled ? Colors.white : AppColors.buttonDisabledFg,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
    );
  }
}

class _TaskDropdown extends StatelessWidget {
  final bool isDark;
  final ProjectItem? selectedTask;
  final ValueChanged<ProjectItem?> onChanged;

  const _TaskDropdown({
    required this.isDark,
    required this.selectedTask,
    required this.onChanged,
  });

  Future<List<ProjectItem>> _search(BuildContext context, String pattern) async {
    final term = pattern.trim().toLowerCase();
    final tasks = context.read<TimesheetProvider>().tasks;
    if (term.isEmpty) return tasks;
    return tasks
        .where((t) =>
            t.name.toLowerCase().contains(term) ||
            t.projectName.toLowerCase().contains(term))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TimesheetProvider>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            text: 'Select Task',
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
        MoboTypeaheadField<ProjectItem>(
          selectedItem: selectedTask,
          onChanged: onChanged,
          isDark: isDark,
          isLoading: provider.isLoading,
          hintText: 'Search task...',
          emptyText: 'No tasks found',
          popupMaxHeight: 320,
          displayText: (t) => t.name,
          compareFn: (a, b) => a.id == b.id,
          suggestionsCallback: (pattern) => _search(context, pattern),
          itemBuilder: (ctx, item) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.manrope(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                if (item.projectName.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.projectName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.manrope(
                        fontSize: 12, color: Colors.grey[500]),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
