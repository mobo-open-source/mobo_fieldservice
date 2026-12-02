import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_feild_service/shared/widgets/sheets/task_form_sheet_shell.dart';
import 'package:shimmer/shimmer.dart';

import '../../model/task_model.dart';
import '../../services/task_service.dart';
import '../../pages/task_detail_screen.dart';
import 'shimmer_bone.dart';
import 'task_section_widgets.dart';

/// Matches the "Xh Ym" duration format used elsewhere for task hours
/// (Allocated/Effective/Total Time Spent band, Timesheet tab).
String _fmtHours(double hours) {
  final totalMinutes = (hours * 60).round();
  final h = totalMinutes ~/ 60;
  final m = totalMinutes % 60;
  if (h == 0) return '${m}m';
  if (m == 0) return '${h}h';
  return '${h}h ${m}m';
}

/// Body of the task detail "Subtasks" tab.
/// Loads the task's child tasks, lists them in a horizontally scrollable table with
/// a shortcut to open each one, and lets the user add a new subtask.
class SubtasksContent extends StatefulWidget {
  /// Parent task whose subtasks are listed.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;
  const SubtasksContent({super.key, required this.task, required this.isDark});

  @override
  State<SubtasksContent> createState() => _SubtasksContentState();
}

/// State for [SubtasksContent]: owns the loaded subtask rows and the navigation spinner.
class _SubtasksContentState extends State<SubtasksContent> {
  /// Subtask rows (`id`, `name`) from Odoo, or null until the first load completes.
  List<Map<String, dynamic>>? _subtasks;
  /// True while the subtasks are being fetched (shows the skeleton).
  bool _loading = true;
  /// Controller shared by the horizontal scroll view and its always-visible scrollbar.
  final ScrollController _horizontalController = ScrollController();

  /// True while a tapped subtask is being fetched, which blocks further taps.
  bool _navigating = false;
  /// Id of the subtask being opened, used to show the spinner on its row only.
  int? _navigatingTaskId;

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

  /// Fetches the subtasks of the current task and refreshes the list.
  Future<void> _load() async {
    setState(() => _loading = true);
    final data = await TaskService().fetchSubtasks(widget.task.id);
    if (mounted) {
      setState(() {
        _subtasks = data;
        _loading = false;
      });
    }
  }

  /// Fetches the full subtask by [taskId] and replaces the current screen with its detail page.
  /// Shows an error snackbar when the subtask cannot be loaded.
  Future<void> _navigate(int taskId) async {
    if (_navigating) return;
    setState(() {
      _navigating = true;
      _navigatingTaskId = taskId;
    });
    final task = await TaskService().fetchTaskById(taskId);
    if (!mounted) return;
    setState(() {
      _navigating = false;
      _navigatingTaskId = null;
    });
    if (task != null) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => TaskDetailScreen(task: task),
        ),
      );
    } else {
      CustomSnackbar.showError(context, 'Could not open subtask details.');
    }
  }

  /// Opens the "Add Subtask" bottom sheet; the list reloads after a subtask is created.
  void _showAddSubtaskSheet() {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddSubtaskSheet(
        parentTask: widget.task,
        isDark: widget.isDark,
        onCreated: _load,
      ),
    );
  }

  @override
  /// Builds the add header, the total sub-task time line and the subtasks table
  /// (or the empty card). Shows a skeleton while loading.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;

    if (_loading) return _SubtasksShimmer(isDark: isDark);

    final items = _subtasks ?? [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TaskAddHeader(
          title: 'Subtasks',
          itemCount: items.length,
          addLabel: 'Add Subtask',
          onAdd: _showAddSubtaskSheet,
          isDark: isDark,
        ),

        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Time Spent on Sub-tasks: ',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
              ),
              Text(
                _fmtHours(widget.task.subtaskEffectiveHours),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ],
          ),
        ),

        if (items.isEmpty)
          TaskEmptyCard(
            icon: HugeIcons.strokeRoundedTaskDone01,
            title: 'No Subtasks',
            subtitle: 'No subtasks have been added to this task.',
            isDark: isDark,
          )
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
                    isDark ? Colors.grey[500] : AppColors.primary.withValues(alpha: 0.6),
                  ),
                  trackColor: WidgetStateProperty.all(
                    isDark ? Colors.grey[800] : Colors.grey[200],
                  ),
                  trackBorderColor: WidgetStateProperty.all(
                    isDark ? Colors.grey[700] : Colors.grey[300],
                  ),
                  interactive: true,
                ),
              ),
              child: Scrollbar(
                controller: _horizontalController,
                thumbVisibility: true,
                trackVisibility: true,
                child: SingleChildScrollView(
                  controller: _horizontalController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: 10),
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
                        0: FixedColumnWidth(50),
                        1: FixedColumnWidth(200),
                        2: FixedColumnWidth(100),
                      },
                      children: [
                        TableRow(
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF3A3A3A)
                                : const Color(0xFFF8F9FA),
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(6),
                              topRight: Radius.circular(6),
                            ),
                          ),
                          children: [
                            _headerCell('#', isDark),
                            _headerCell('Name', isDark),
                            _headerCell('Action', isDark),
                          ],
                        ),
                        ...items.asMap().entries.map((entry) {
                          final index = entry.key;
                          final line = entry.value;

                          final taskName = line['name']?.toString() ?? '';
                          final taskId = line['id'] as int?;

                          final isNavigatingThis =
                              _navigating && _navigatingTaskId == taskId;

                          return TableRow(
                            children: [
                              _dataCell('${index + 1}.', isDark),
                              _dataCell(taskName.isNotEmpty ? taskName : '—', isDark),
                              TableCell(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 12),
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: InkWell(
                                      onTap: taskId != null
                                          ? () => _navigate(taskId)
                                          : null,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: primaryColor,
                                          borderRadius:
                                              BorderRadius.circular(16),
                                        ),
                                        child: isNavigatingThis
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child:
                                                    MoboLoader(color: Colors.white),
                                              )
                                            : const Icon(
                                                Icons.arrow_forward_ios_rounded,
                                                color: Colors.white,
                                                size: 14,
                                              ),
                                      ),
                                    ),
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
          ),
      ],
    );
  }

  /// Builds a table header cell showing [text].
  TableCell _headerCell(String text, bool isDark) => TableCell(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.grey[800],
            ),
          ),
        ),
      );

  /// Builds a table body cell showing [text], optionally tinted with [color].
  TableCell _dataCell(String text, bool isDark, {Color? color}) => TableCell(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: color ?? (isDark ? Colors.grey[300] : Colors.grey[700]),
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
}

// ── Add Subtask Bottom Sheet ──────────────────────────────────────────────────

/// Bottom sheet form that creates a subtask (name and optional description) under [parentTask].
class _AddSubtaskSheet extends StatefulWidget {
  /// Task the new subtask is created under; its project is reused.
  final TaskModel parentTask;
  /// Whether the dark theme colours are used.
  final bool isDark;
  /// Called after the subtask has been created successfully.
  final VoidCallback onCreated;

  const _AddSubtaskSheet({
    required this.parentTask,
    required this.isDark,
    required this.onCreated,
  });

  @override
  State<_AddSubtaskSheet> createState() => _AddSubtaskSheetState();
}

/// State for [_AddSubtaskSheet]: holds the form controllers and the saving flag.
class _AddSubtaskSheetState extends State<_AddSubtaskSheet> {
  /// Controller for the required task name field.
  final _nameCtrl = TextEditingController();
  /// Controller for the optional description field.
  final _descCtrl = TextEditingController();
  /// Key used to validate the form before saving.
  final _formKey = GlobalKey<FormState>();
  /// True while the create request is in flight (disables the buttons).
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  /// Whether the Create button is enabled, i.e. a non-blank name has been entered.
  bool get _canSubmit => _nameCtrl.text.trim().isNotEmpty;

  /// Validates the form and creates the subtask on the server.
  /// On success closes the sheet and notifies [onCreated]; on failure shows the
  /// server's first error line (or a generic message).
  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final id = await TaskService().createTask(
      name: _nameCtrl.text.trim(),
      projectId: widget.parentTask.projectId!,
      parentId: widget.parentTask.id,
      description: _descCtrl.text.trim().isEmpty ? null : _descCtrl.text.trim(),
    );

    if (!mounted) return;
    setState(() => _saving = false);

    if (id != null) {
      Navigator.pop(context);
      widget.onCreated();
      CustomSnackbar.showSuccess(context, 'Subtask created successfully');
    } else {
      // Show the real reason -- notably the "took too long, check the list
      // before trying again" notice, which a bare "try again" would contradict
      // and invite a duplicate.
      final reason = TaskService.lastCreateError;
      CustomSnackbar.showError(
        context,
        reason == null || reason.isEmpty
            ? 'Failed to create subtask. Please try again.'
            : reason.split('\n').first,
      );
    }
  }

  @override
  /// Builds the sheet: name and description fields plus the Cancel/Create buttons.
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final fillColor = AppColors.inputFill(isDark);

    return TaskFormSheetShell(
      isDark: isDark,
      title: 'Add Subtask',
      subtitle: widget.parentTask.name,
      spacingAfterTitleRow: 14,
      filledCloseButton: false,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                  // Grey separator under the header
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: isDark ? Colors.white12 : Colors.grey.shade300,
                  ),
                  const SizedBox(height: 16),

                  // Name field
                  Text.rich(
                    TextSpan(
                      text: 'Task Name',
                      style: GoogleFonts.manrope(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF7F7F7F),
                      ),
                      children: const [
                        TextSpan(
                          text: ' *',
                          style: TextStyle(
                              color: AppColors.error, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _nameCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    style: TextStyle(
                        color: isDark ? Colors.white : Colors.black,
                        fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Enter subtask name',
                      hintStyle: TextStyle(
                          color: isDark ? Colors.white38 : Colors.black38,
                          fontSize: 14),
                      filled: true,
                      fillColor: fillColor,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: primaryColor, width: 1.5),
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                            color: AppColors.statusRed, width: 1.5),
                      ),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Name is required' : null,
                  ),
                  const SizedBox(height: 14),

                  // Description field
                  Text.rich(
                    TextSpan(
                      text: 'Description',
                      style: GoogleFonts.manrope(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF7F7F7F),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _descCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    maxLines: 3,
                    style: TextStyle(
                        color: isDark ? Colors.white : Colors.black,
                        fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Enter description (optional)',
                      hintStyle: TextStyle(
                          color: isDark ? Colors.white38 : Colors.black38,
                          fontSize: 14),
                      filled: true,
                      fillColor: fillColor,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: primaryColor, width: 1.5),
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(
                            color: AppColors.statusRed, width: 1.5),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Action buttons
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton(
                            onPressed:
                                _saving ? null : () => Navigator.pop(context),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: primaryColor,
                              backgroundColor:
                                  isDark ? Colors.transparent : Colors.white,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              side: const BorderSide(
                                  color: primaryColor, width: 1.5),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text(
                              'Cancel',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: (_saving || !_canSubmit) ? null : _save,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryColor,
                              foregroundColor: Colors.white,
                              // Inactive: #BDBDBD + white text (grey[700] in
                              // dark); Mobo while creating.
                              disabledBackgroundColor: _saving
                                  ? primaryColor
                                  : isDark
                                  ? const Color(0xFF616161)
                                  : const Color(0xFFBDBDBD),
                              disabledForegroundColor: Colors.white,
                              elevation: 0,
                              padding:
                                  const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: _saving
                                ? const ButtonLoading(label: 'Creating...')
                                : const Text(
                                    'Create',
                                    style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold),
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}

/// Skeleton shown while the subtasks tab loads, mimicking the table rows.
class _SubtasksShimmer extends StatelessWidget {
  /// Whether the dark theme colours are used.
  final bool isDark;
  const _SubtasksShimmer({required this.isDark});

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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ShimmerBone(width: 150, height: 13, base: base),
                  const SizedBox(width: 6),
                  ShimmerBone(width: 40, height: 13, base: base),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                children: [
                  ShimmerBone(width: 16, height: 12, base: base),
                  const SizedBox(width: 8),
                  Expanded(flex: 4, child: ShimmerBone(width: 36, height: 12, base: base)),
                  Expanded(flex: 3, child: ShimmerBone(width: 55, height: 12, base: base)),
                  Expanded(flex: 3, child: ShimmerBone(width: 55, height: 12, base: base)),
                  ShimmerBone(width: 36, height: 12, base: base),
                ],
              ),
            ),
            Divider(height: 1, color: divColor),
            for (int i = 0; i < 4; i++) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                child: Row(
                  children: [
                    ShimmerBone(width: 16, height: 13, base: base),
                    const SizedBox(width: 8),
                    Expanded(flex: 4, child: ShimmerBone(width: 90, height: 13, base: base)),
                    Expanded(flex: 3, child: ShimmerBone(width: 70, height: 13, base: base)),
                    Expanded(flex: 3, child: ShimmerBone(width: 60, height: 13, base: base)),
                    ShimmerBone(width: 42, height: 26, base: base, radius: 20),
                  ],
                ),
              ),
              if (i < 3) Divider(height: 1, color: divColor, indent: 18, endIndent: 18),
            ],
            Divider(height: 1, color: divColor),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  ShimmerBone(width: 90, height: 13, base: base),
                  ShimmerBone(width: 28, height: 26, base: base, radius: 20),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
