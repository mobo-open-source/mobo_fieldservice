import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import '../../../core/const/timer_rules.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../model/project_item_model.dart';
import '../provider/timesheet_provider.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../../shared/widgets/pickers/duration_picker_sheet.dart';
import '../../../shared/widgets/forms/voice_note_field.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Dialog shown when a timer is stopped, to confirm the duration and describe the work before saving the timesheet.
///
/// Adjusting the time is possible through the duration picker; the description can
/// be dictated. It pops with true when the entry was saved and false otherwise.
class TimesheetEntrySheet extends StatefulWidget {
  /// The task or shift the timer ran on.
  final ProjectItem task;
  /// Id of the timesheet line created when the timer started.
  final int timesheetId;
  /// Time recorded by the timer; the dialog starts from this value.
  final Duration elapsed;

  const TimesheetEntrySheet({
    super.key,
    required this.task,
    required this.timesheetId,
    required this.elapsed,
  });

  /// Shows the dialog and returns whether the timesheet was saved.
  ///
  /// Reuses the app's shared [TimesheetProvider], which owns the running timer.
  static Future<bool> show(
    BuildContext context, {
    required ProjectItem task,
    required int timesheetId,
    required Duration elapsed,
  }) async {
    // Reuse the app's single global TimesheetProvider (the same one that
    // owns the running timer this sheet is saving/cancelling) instead of
    // creating a fresh instance — a second instance would redundantly
    // re-read the persisted timer state from disk and re-register its own
    // app-lifecycle observer on every "Save Entry" tap for no benefit, since
    // this sheet only ever needs the shared `stopTimer`/`isSubmitting` bits.
    final timerProv = context.read<TimesheetProvider>();
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ChangeNotifierProvider.value(
        value: timerProv,
        child: TimesheetEntrySheet(
          task: task,
          timesheetId: timesheetId,
          elapsed: elapsed,
        ),
      ),
    );
    return result ?? false;
  }

  @override
  State<TimesheetEntrySheet> createState() => _TimesheetEntrySheetState();
}

/// State for [TimesheetEntrySheet]; owns the description, speech input and save flow.
class _TimesheetEntrySheetState extends State<TimesheetEntrySheet> {
  /// Controller of the description field.
  final _descCtrl = TextEditingController();
  /// Speech recognizer used to dictate the description.
  final _speech = stt.SpeechToText();
  /// Whether speech recognition is currently active.
  bool _isListening = false;
  /// Whether speech recognition initialised successfully on this device.
  bool _speechAvailable = false;
  /// Description text as it was before the current speech session started.
  String _textBeforeSpeech = '';

  // base text before current speech session

  /// Editable copy of the timer's elapsed duration. Started at 1 second (or
  /// any sub-minute value) it would otherwise be impossible to save — there
  /// was previously no way to adjust it before the minimum-1-minute rule was
  /// enforced, so tapping Save would just fail with no way to fix it.
  late Duration _elapsed = minimumTimesheet(widget.elapsed);

  /// Set when a save attempt fails, shown inline instead of relying solely on
  /// a SnackBar — a SnackBar is anchored to the page's Scaffold underneath
  /// this dialog's modal barrier, so it renders behind/obscured by the
  /// barrier and is easy to miss while the dialog is still open on top.
  String? _errorText;

  /// Whether the duration is at least one minute, the minimum Odoo accepts.
  bool get _isDurationValid => _elapsed.inSeconds >= 60;

  @override
  void initState() {
    super.initState();
    _initSpeech();
  }

  /// Initialises speech recognition and stops the listening state on errors or when it ends.
  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onError: (_) => setState(() => _isListening = false),
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          setState(() => _isListening = false);
        }
      },
    );
    setState(() {});
  }

  /// Starts or stops dictation into the description field.
  ///
  /// Interim results replace only the spoken portion; a final result becomes the new
  /// base text. Shows an error snackbar when speech recognition is unavailable.
  Future<void> _toggleListening() async {
    if (!_speechAvailable) {
      CustomSnackbar.showError(
        context,
        'Speech recognition not available on this device.',
      );
      return;
    }
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
    } else {
      _textBeforeSpeech = _descCtrl.text;
      setState(() => _isListening = true);
      await _speech.listen(
        onResult: (result) {
          final words = result.recognizedWords;
          if (words.isNotEmpty) {
            // Replace only the speech portion so interim results don't stack up
            final base = _textBeforeSpeech;
            _descCtrl.text = base.isEmpty ? words : '$base $words';
            _descCtrl.selection = TextSelection.fromPosition(
              TextPosition(offset: _descCtrl.text.length),
            );

            // On a final result, lock in the text as the new base
            if (result.finalResult) {
              _textBeforeSpeech = _descCtrl.text;
            }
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

  @override
  void dispose() {
    _speech.stop();
    _descCtrl.dispose();
    super.dispose();
  }

  /// Formats [d] as `HH:MM:SS`.
  String _formatElapsed(Duration d) {
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  /// Closes the dialog without saving (pops false).
  void _cancel() {
    Navigator.of(context).pop(false);
  }

  /// Lets the user adjust the duration through the shared duration picker and clears any error.
  Future<void> _pickDuration() async {
    final hours = await DurationPickerSheet.pickHours(
      context,
      initialHours: _elapsed.inSeconds / 3600.0,
    );
    if (hours != null) {
      setState(() {
        _elapsed = Duration(seconds: (hours * 3600).round());
        _errorText = null;
      });
    }
  }

  /// Saves the timesheet through [provider] and closes the dialog with true on success.
  ///
  /// Rejects durations under one minute, clears the global timer right after a
  /// successful save, and otherwise shows the error inline.
  Future<void> _submit(TimesheetProvider provider) async {
    if (!_isDurationValid) {
      setState(
        () => _errorText =
            'Minimum duration is 1 minute — tap the duration above to adjust it.',
      );
      return;
    }

    final ok = await provider.stopTimer(
      taskId: widget.task.id,
      timesheetId: widget.timesheetId,
      elapsed: _elapsed,
      description: _descCtrl.text.trim(),
    );
    if (!mounted) return;
    if (ok) {
      // Stop the global timer the instant the save succeeds, from right
      // here — not from the screen that opened this dialog. That caller's
      // `_onStop` used to do this after awaiting the dialog's result, which
      // depended on that screen still being mounted at that point; if it
      // wasn't (e.g. the task page had since been popped/rebuilt), the
      // clear was silently skipped and the timer was left stuck paused. The
      // provider itself is a singleton, so calling it here is unaffected by
      // whatever happens to the calling screen while this dialog was open.
      provider.clearGlobalTimer();
      if (!mounted) return;
      CustomSnackbar.show(
        context: context,
        title: 'Timesheet Saved',
        message:
            'Logged ${_formatElapsed(_elapsed)} for "${widget.task.name}".',
        type: SnackbarType.success,
      );
      Navigator.of(context).pop(true);
    } else {
      setState(
        () => _errorText = provider.error ?? 'Failed to save timesheet.',
      );
    }
  }

  /// Standard boxed notice (icon + tinted background + border) used for both
  /// the sub-minute-duration warning and a save failure — plain colored text
  /// alone read as an unstyled label rather than a warning. Uses the same
  /// alpha-tinted-background convention as the rest of the app's inline error
  /// banners (e.g. the company selector's error banner): a solid semantic
  /// icon color, that color tinted for the background/border, and
  /// theme-aware (not colored) message text.
  Widget _banner({
    required bool isDark,
    required IconData icon,
    required Color semantic,
    required String text,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: semantic.withValues(alpha: isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: semantic.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: semantic, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white70 : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TimesheetProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return PopScope(
      // Block the hardware-back dismissal while a save is in flight, same
      // as the disabled Cancel button below — an in-flight stopTimer() call
      // shouldn't be interrupted.
      canPop: !provider.isSubmitting,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) return;
        // Whatever this dialog was closed with — the Cancel button, the
        // hardware back gesture, or a successful save — resume the timer
        // here, tied to the dialog's own closing rather than to the calling
        // screen's post-await code. A successful save already cleared the
        // timer above, which makes `_stopwatch` null, so this is a no-op in
        // that case; it only actually resumes a session that's still
        // paused and wasn't saved. Doing it this way means the outcome no
        // longer depends on the calling screen still being mounted by the
        // time this dialog finishes closing.
        provider.resumeGlobalTimer();
      },
      child: Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        backgroundColor: isDark ? AppColors.cardDark : Colors.white,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title
              Text(
                'Save Timesheet',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 6),

              // Duration in pink — tap to adjust via the shared duration picker
              GestureDetector(
                onTap: _pickDuration,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Duration: ${_formatElapsed(_elapsed)}',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: primaryColor,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.edit_rounded,
                      size: 14,
                      color: primaryColor,
                    ),
                  ],
                ),
              ),
              if (!_isDurationValid) ...[
                const SizedBox(height: 8),
                _banner(
                  isDark: isDark,
                  icon: Icons.warning_amber_rounded,
                  semantic: Colors.orange,
                  text: 'Minimum duration is 1 minute — tap above to adjust.',
                ),
              ],
              if (_errorText != null) ...[
                const SizedBox(height: 8),
                _banner(
                  isDark: isDark,
                  icon: Icons.error_outline,
                  semantic: Colors.red,
                  text: _errorText!,
                ),
              ],
              const SizedBox(height: 18),

              // Description field
              VoiceNoteField(
                controller: _descCtrl,
                isListening: _isListening,
                onToggleListening: _toggleListening,
                isDark: isDark,
                hintText: 'What did you work on?',
                maxLines: 4,
                minLines: 4,
              ),
              const SizedBox(height: 20),

              // Buttons
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _descCtrl,
                builder: (_, value, _) {
                  final hasText = value.text.trim().isNotEmpty;
                  final canSave = hasText && _isDurationValid;
                  return Row(
                    children: [
                      // Cancel — outlined
                      Expanded(
                        child: OutlinedButton(
                          onPressed: provider.isSubmitting ? null : _cancel,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            side: const BorderSide(
                              color: primaryColor,
                              width: 1.5,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 15,
                              color: primaryColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),

                      // Save — grey (shared disabled style) when empty, primary pink when typed
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          child: ElevatedButton(
                            onPressed: (provider.isSubmitting || !canSave)
                                ? null
                                : () => _submit(provider),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryColor,
                              foregroundColor: Colors.white,
                              // Mobo while saving; grey = nothing to save.
                              disabledBackgroundColor: provider.isSubmitting
                                  ? primaryColor
                                  : AppColors.buttonDisabledBg(isDark),
                              disabledForegroundColor: provider.isSubmitting
                                  ? Colors.white
                                  : AppColors.buttonDisabledFg,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: provider.isSubmitting
                                ? const ButtonLoading(label: 'Saving...')
                                : const Text(
                                    'Save',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 15,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
