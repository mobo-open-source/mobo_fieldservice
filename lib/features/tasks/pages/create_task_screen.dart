import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobo_feild_service/shared/widgets/pinned_action_bar.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/badges/task_status_colors.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_form_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_search_dropdown_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_section_card.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_selector_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/mobo_bool_field.dart';
import 'package:mobo_feild_service/shared/widgets/forms/multi_select_tags_dropdown.dart';
import 'package:mobo_feild_service/shared/widgets/toggles/mobo_checkbox.dart';
import '../services/task_service.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/customer_typeahead_field.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/duration_picker_sheet.dart';
import 'package:mobo_feild_service/shared/widgets/dialogs/confirm_discard_dialog.dart';
import 'package:mobo_feild_service/core/services/planning_fsm_service.dart';
import '../widgets/detail/timesheet_content.dart'
    show PendingTimesheetLine, showPendingTimesheetSheet;

/// Form for creating a Field Service task (Odoo `project.task`).
///
/// Pops with `true` once the task is created. With [odoo20ProjectTask] it
/// instead creates a plain project task on behalf of a shift form and pops
/// with that task's details.
class CreateTaskScreen extends StatefulWidget {
  /// Odoo 20 only: create a plain `project.task` (the "Create New" of a
  /// shift's Task field, like the web's Search: Task dialog) instead of a
  /// visit. Only Title and Project are required, the Field Service-only
  /// fields are hidden, and the screen pops with the new task as
  /// `{'id', 'name', 'project_id'}`. Never set on Odoo 17-19.
  final bool odoo20ProjectTask;

  /// Pre-selected project (`{'id', 'name'}`) for [odoo20ProjectTask].
  final Map<String, dynamic>? initialProject;

  const CreateTaskScreen({
    super.key,
    this.odoo20ProjectTask = false,
    this.initialProject,
  });
  @override
  State<CreateTaskScreen> createState() => _CreateTaskScreenState();
}

/// State for [CreateTaskScreen]: holds the form values, the option lists loaded
/// from Odoo and the overlay pickers.
class _CreateTaskScreenState extends State<CreateTaskScreen> {
  /// Service used for every Odoo call made by this form.
  final _service    = TaskService();
  /// Key of the form, used to run field validators on submit.
  final _formKey    = GlobalKey<FormState>();
  /// Scroll controller of the form list.
  final _scrollCtrl = ScrollController();

  /// Plain text fields
  final _titleCtrl = TextEditingController();
  /// Allocated hours as decimal text; recalculated when both planned dates are set.
  final _hoursCtrl = TextEditingController();
  /// Contact number; filled from the selected customer.
  final _phoneCtrl = TextEditingController();
  /// Free-text task description.
  final _descriptionCtrl = TextEditingController();

  /// Meta lists loaded once
  List<Map<String, dynamic>> _projects   = [];
  /// Stages of the selected project (`{id, name}` maps).
  List<Map<String, dynamic>> _stages     = [];
  /// Available worksheet templates.
  List<Map<String, dynamic>> _worksheets = [];
  /// Users that can be assigned to the task.
  List<Map<String, dynamic>> _users      = [];
  /// Available task tags.
  List<Map<String, dynamic>> _tags       = [];

  /// Selections
  Map<String, dynamic>? _selectedProject;
  /// Currently selected stage, or null.
  Map<String, dynamic>? _selectedStage;
  /// Currently selected worksheet template, or null.
  Map<String, dynamic>? _selectedWorksheet;
  /// Ids of the selected assignees.
  final Set<int> _assigneeIds = {};
  /// Ids of the selected tags.
  final Set<int> _tagIds      = {};
  /// Currently selected customer (partner), or null.
  Map<String, dynamic>? _selectedCustomer;
  /// Selected priority (number of filled stars), capped by [_maxPriority].
  int       _priority     = 0;
  /// Odoo 17/18 only support priority 0-1 (Low/High) vs 0-3 (+Medium/Urgent)
  /// on 19+ — bounds how many stars are selectable so the value saved is
  /// always valid for the connected server. Defaults to 3 until probed.
  int       _maxPriority  = 3;
  /// Planned start; not used in project-task mode.
  DateTime? _plannedStart;
  /// Planned end; in project-task mode this is the task deadline.
  DateTime? _plannedEnd;
  /// Whether the task is flagged as under warranty.
  bool      _underWarranty = false;

  /// FSM feature flags — false until confirmed by Odoo settings fetch
  bool _showWorksheetSection = false;
  /// Whether the "Under Warranty" switch is offered.
  bool _showWarrantySection  = false;

  /// Odoo 20 project-task mode: the web task form's Timesheets tab -- lines
  /// typed in now and created together with the task. Shown only when the
  /// selected project uses timesheets.
  final List<PendingTimesheetLine> _timesheetLines = [];
  /// Whether the selected project uses timesheets, so the Timesheets section is shown.
  bool _timesheetsAllowed = false;
  /// Counter that lets [_checkTimesheets] discard the result of an outdated call.
  int _timesheetCheck = 0;

  /// Whether the option lists are still loading (shows a loader instead of the form).
  bool _loadingMeta = true;
  /// Whether the task is being saved (disables the submit button).
  bool _saving      = false;

  /// Whether the screen runs in Odoo 20 plain-project-task mode.
  bool get _projectTaskMode => widget.odoo20ProjectTask;

  /// Whether the required fields are filled: title and project, plus customer
  /// and at least one assignee outside project-task mode.
  bool get _canSubmit => _projectTaskMode
      // A plain project task needs only its title and project (web form).
      ? _titleCtrl.text.trim().isNotEmpty && _selectedProject != null
      : _titleCtrl.text.trim().isNotEmpty &&
            _selectedProject != null &&
            _selectedCustomer != null &&
            _assigneeIds.isNotEmpty;

  /// The project the screen opened with: the one handed in by the shift
  /// form, or the Field Service project it picked itself. Not the user's
  /// change, so it alone doesn't ask before leaving.
  int? _startProjectId;

  /// Whether the user has entered anything beyond the initial state, in which
  /// case leaving asks for confirmation.
  bool get _hasChanges =>
      _titleCtrl.text.trim().isNotEmpty ||
      _selectedProject?['id'] != _startProjectId ||
      _selectedCustomer != null ||
      _assigneeIds.isNotEmpty ||
      _tagIds.isNotEmpty ||
      _phoneCtrl.text.trim().isNotEmpty ||
      _descriptionCtrl.text.trim().isNotEmpty ||
      _hoursCtrl.text.trim().isNotEmpty ||
      _plannedStart != null ||
      _plannedEnd != null ||
      _priority > 0 ||
      _timesheetLines.isNotEmpty;

  /// Closes the screen, first asking for confirmation when there are unsaved
  /// changes.
  Future<void> _maybeLeave() async {
    if (!_hasChanges) {
      Navigator.pop(context);
      return;
    }
    final discard = await ConfirmDiscardDialog.show(context);
    if (discard == true && mounted) Navigator.pop(context);
  }

  /// ── Typeahead controllers / focus / links ─────────────────────────────────

  /// Project
  final _projectCtrl  = TextEditingController();
  final _projectFocus = FocusNode();
  final _projectLink  = LayerLink();
  OverlayEntry? _projectOverlay;

  /// Stage
  final _stageCtrl  = TextEditingController();
  final _stageFocus = FocusNode();
  final _stageLink  = LayerLink();
  OverlayEntry? _stageOverlay;

  /// Worksheet
  final _worksheetCtrl  = TextEditingController();
  final _worksheetFocus = FocusNode();
  final _worksheetLink  = LayerLink();
  OverlayEntry? _worksheetOverlay;

  /// Assignees (checkbox overlay — same pattern as tags)
  final _assigneeLink  = LayerLink();
  OverlayEntry? _assigneeOverlay;

  /// Tags (checkbox overlay, no text search needed)
  final _tagFocus = FocusNode();
  final _tagLink  = LayerLink();
  OverlayEntry? _tagOverlay;

  /// Shows the project suggestion list under the field, unless a project is
  /// already selected or the list is already open.
  void _showProjectOverlay() {
    if (_selectedProject != null) return;
    if (_projectOverlay != null) return;
    _showSimpleOverlay(
      link: _projectLink,
      overlayRef: (e) => _projectOverlay = e,
      items: _filterList(_projects, _projectCtrl.text),
      onSelect: (item) {
        setState(() => _selectedProject = item);
        _projectCtrl.text = item['name']?.toString() ?? '';
        _projectOverlay?.remove();
        _projectOverlay = null;
        _projectFocus.unfocus();
        _loadStagesForProject((item['id'] as num).toInt());
      },
    );
  }

  /// Shows the stage suggestion list (with stage colour dots), unless a stage is
  /// already selected or the list is already open.
  void _showStageOverlay() {
    if (_selectedStage != null) return;
    if (_stageOverlay != null) return;
    _showSimpleOverlay(
      link: _stageLink,
      overlayRef: (e) => _stageOverlay = e,
      items: _filterList(_stages, _stageCtrl.text),
      onSelect: (item) {
        setState(() => _selectedStage = item);
        _stageCtrl.text = item['name']?.toString() ?? '';
        _stageOverlay?.remove();
        _stageOverlay = null;
        _stageFocus.unfocus();
      },
      colorFn: (name) => _stageColor(name),
    );
  }

  /// Shows the worksheet template suggestion list, unless one is already
  /// selected or the list is already open.
  void _showWorksheetOverlay() {
    if (_selectedWorksheet != null) return;
    if (_worksheetOverlay != null) return;
    _showSimpleOverlay(
      link: _worksheetLink,
      overlayRef: (e) => _worksheetOverlay = e,
      items: _filterList(_worksheets, _worksheetCtrl.text),
      onSelect: (item) {
        setState(() => _selectedWorksheet = item);
        _worksheetCtrl.text = item['name']?.toString() ?? '';
        _worksheetOverlay?.remove();
        _worksheetOverlay = null;
        _worksheetFocus.unfocus();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    _titleCtrl.addListener(_rebuild);
    _setupFocusListener(_projectFocus,
        onFocus: _showProjectOverlay,
        onBlur: () => _removeOverlay(_projectOverlay, (_) => _projectOverlay = null));
    _setupFocusListener(_stageFocus,
        onFocus: _showStageOverlay,
        onBlur: () => _removeOverlay(_stageOverlay, (_) => _stageOverlay = null));
    _setupFocusListener(_worksheetFocus,
        onFocus: _showWorksheetOverlay,
        onBlur: () => _removeOverlay(_worksheetOverlay, (_) => _worksheetOverlay = null));
    _loadMeta();
  }

  /// Runs [onFocus] when [node] gains focus and [onBlur] shortly after it loses
  /// it; the delay lets a tap on an overlay item register before the overlay
  /// is removed.
  void _setupFocusListener(FocusNode node,
      {VoidCallback? onFocus, VoidCallback? onBlur}) {
    node.addListener(() {
      if (node.hasFocus) {
        onFocus?.call();
      } else {
        Future.delayed(const Duration(milliseconds: 180), () {
          if (mounted) onBlur?.call();
        });
      }
    });
  }

  @override
  void dispose() {
    _removeAllOverlays();
    _titleCtrl.removeListener(_rebuild);
    for (final c in [
      _titleCtrl, _hoursCtrl, _phoneCtrl, _descriptionCtrl,
      _projectCtrl, _stageCtrl, _worksheetCtrl,
    ]) {
      c.dispose();
    }
    for (final f in [
      _projectFocus, _stageFocus, _worksheetFocus, _tagFocus,
    ]) {
      f.dispose();
    }
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// Rebuilds the form; used as a text listener so the submit button state
  /// follows the title.
  void _rebuild() => setState(() {});

  /// Removes every open suggestion overlay.
  void _removeAllOverlays() {
    _projectOverlay?.remove();   _projectOverlay  = null;
    _stageOverlay?.remove();     _stageOverlay    = null;
    _worksheetOverlay?.remove(); _worksheetOverlay = null;
    _assigneeOverlay?.remove();  _assigneeOverlay  = null;
    _tagOverlay?.remove();       _tagOverlay       = null;
  }

  /// Removes [entry] from the screen and clears its reference through [setter].
  void _removeOverlay(OverlayEntry? entry, void Function(dynamic) setter) {
    entry?.remove();
    setter(null);
  }

  /// ── Load meta ──────────────────────────────────────────────────────────────

  /// Loads the option lists (projects, worksheet templates, users, tags, Field
  /// Service settings and the maximum priority) in parallel, then pre-selects the
  /// FSM project and loads its stages. Delegates to [_loadProjectTaskMeta] in
  /// project-task mode.
  Future<void> _loadMeta() async {
    if (_projectTaskMode) return _loadProjectTaskMeta();
    final results = await Future.wait([
      _service.fetchProjectOptions(),
      _service.fetchWorksheetTemplates(),
      _service.fetchUsers(),
      _service.fetchTags(),
      _service.fetchFsmSettings(),
      _service.maxPriorityForServer(),
    ]);
    if (!mounted) return;
    final fsmSettings = results[4] as ({bool worksheetEnabled, bool warrantyEnabled});
    final projectOptions = results[0] as ProjectOptions;
    // Like Odoo's new Field Service task: its Field Service project is
    // already filled in (the only kind of project the app works with).
    final preselected = _selectedProject == null
        ? projectOptions.preselected
        : null;
    setState(() {
      _projects               = projectOptions.projects;
      if (preselected != null) {
        _selectedProject      = preselected;
        _startProjectId       = (preselected['id'] as num).toInt();
      }
      _stages                 = [];
      _worksheets             = results[1] as List<Map<String, dynamic>>;
      _users                  = results[2] as List<Map<String, dynamic>>;
      _tags                   = results[3] as List<Map<String, dynamic>>;
      _showWorksheetSection   = fsmSettings.worksheetEnabled;
      _showWarrantySection    = fsmSettings.warrantyEnabled;
      _maxPriority            = results[5] as int;
      if (_priority > _maxPriority) _priority = _maxPriority;
      _loadingMeta            = false;
    });
    if (preselected != null) {
      _loadStagesForProject((preselected['id'] as num).toInt());
    }
  }

  /// Odoo 20 project-task mode: the Field Service project (the app works
  /// with no other), the project's own task stages, users and project tags;
  /// the project handed in by the shift form pre-selected, else Field
  /// Service.
  Future<void> _loadProjectTaskMeta() async {
    final results = await Future.wait([
      PlanningFsmService.projectOptions(),
      _service.fetchUsers(),
      _service.fetchProjectTags(),
    ]);
    if (!mounted) return;
    final options = results[0] as ProjectOptions;
    final projects = List.of(options.projects);
    Map<String, dynamic>? selected = options.preselected;
    final initial = widget.initialProject;
    if (initial != null && initial['id'] != null) {
      // A shift already in another project keeps it for its new task.
      selected = projects.firstWhere(
        (p) => p['id'] == initial['id'],
        orElse: () {
          final synthetic = {'id': initial['id'], 'name': initial['name'] ?? ''};
          projects.insert(0, synthetic);
          return synthetic;
        },
      );
    }
    setState(() {
      _projects = projects;
      _users = results[1] as List<Map<String, dynamic>>;
      _tags = results[2] as List<Map<String, dynamic>>;
      _worksheets = [];
      _showWorksheetSection = false;
      _showWarrantySection = false;
      // project.task has Low / Medium / High / Urgent on Odoo 20.
      _maxPriority = 3;
      _selectedProject = selected;
      _startProjectId =
          selected == null ? null : (selected['id'] as num).toInt();
      _loadingMeta = false;
    });
    if (selected != null) {
      _loadStagesForProject((selected['id'] as num).toInt());
    }
  }

  /// Odoo 20 project-task mode: whether the selected project gets the
  /// Timesheets section. Lines already typed in can't be kept for a project
  /// without timesheets, so they are removed -- and the user is told.
  Future<void> _checkTimesheets(int? projectId) async {
    final check = ++_timesheetCheck;
    final allowed =
        projectId != null && await _service.projectAllowsTimesheets(projectId);
    if (!mounted || check != _timesheetCheck) return;
    final dropped = allowed ? 0 : _timesheetLines.length;
    setState(() {
      _timesheetsAllowed = allowed;
      if (!allowed) _timesheetLines.clear();
    });
    if (dropped > 0) {
      CustomSnackbar.showInfo(
        context,
        'This project does not use timesheets, so the time entries were removed.',
      );
    }
  }

  /// Opens the timesheet sheet and appends the entered line to the pending lines.
  Future<void> _addTimesheetLine() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final line = await showPendingTimesheetSheet(context, isDark: isDark);
    if (line != null && mounted) setState(() => _timesheetLines.add(line));
  }

  /// Opens the timesheet sheet for the pending line at [index] and replaces it
  /// with the edited result.
  Future<void> _editTimesheetLine(int index) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final line = await showPendingTimesheetSheet(
      context,
      isDark: isDark,
      existing: _timesheetLines[index],
    );
    if (line != null && mounted) {
      setState(() => _timesheetLines[index] = line);
    }
  }

  /// Loads the stages of [projectId] (the project's task stages in project-task
  /// mode) and keeps the current stage if it still exists, otherwise selects the
  /// first one. With a null project the stage list and selection are cleared.
  Future<void> _loadStagesForProject(int? projectId) async {
    if (_projectTaskMode) _checkTimesheets(projectId);
    if (projectId == null) {
      setState(() {
        _stages = [];
        _selectedStage = null;
        _stageCtrl.clear();
      });
      return;
    }
    final stages = _projectTaskMode
        ? await _service.fetchProjectTaskStages(projectId)
        : await _service.fetchStageObjects(projectId: projectId);
    if (!mounted) return;
    setState(() {
      _stages = stages;
      if (_stages.isNotEmpty) {
        final hasCurrent = _stages.any((s) => s['id'] == _selectedStage?['id']);
        if (!hasCurrent) {
          _selectedStage = _stages.first;
          _stageCtrl.text = _stages.first['name']?.toString() ?? '';
        }
      } else {
        _selectedStage = null;
        _stageCtrl.clear();
      }
    });
  }

  /// ── Filter helpers

  /// Returns the entries of [list] whose `name` contains [q], ignoring case; the
  /// whole list when [q] is blank.
  List<Map<String, dynamic>> _filterList(
      List<Map<String, dynamic>> list, String q) {
    if (q.trim().isEmpty) return list;
    return list
        .where((item) => (item['name']?.toString() ?? '')
            .toLowerCase()
            .contains(q.toLowerCase()))
        .toList();
  }


  /// ── Simple overlay (single-select: project / stage / worksheet / assignee) ─

  /// Shows a single-select dropdown list anchored to [link]. [onSelect] receives
  /// the tapped item, [overlayRef] receives the created entry so the caller can
  /// remove it later, and [colorFn] optionally maps an item name to a leading
  /// colour dot. Does nothing when [items] is empty.
  void _showSimpleOverlay({
    required LayerLink link,
    required void Function(OverlayEntry) overlayRef,
    required List<Map<String, dynamic>> items,
    required void Function(Map<String, dynamic>) onSelect,
    Color Function(String)? colorFn,
  }) {
    if (items.isEmpty) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fieldWidth = (link.leaderSize != null && link.leaderSize!.width > 0)
        ? link.leaderSize!.width
        : (MediaQuery.of(context).size.width - 64);
    final entry = OverlayEntry(
      builder: (_) => Positioned(
        width: fieldWidth,
        child: CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          offset: const Offset(0, 50),
          child: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(12),
            color: isDark ? AppColors.popupDark : Colors.white,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxHeight: 220,
                ),
                child: ListView.builder(
                  shrinkWrap: true,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: items.length,
                  itemBuilder: (_, i) {
                    final item = items[i];
                    final name = item['name']?.toString() ?? '';
                    final color = colorFn?.call(name);
                    return InkWell(
                      onTap: () => onSelect(item),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 11),
                        child: Row(
                          children: [
                            if (color != null) ...[
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(
                                  color: color,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                name,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: isDark ? Colors.white : Colors.black87,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlayRef(entry);
    Overlay.of(context).insert(entry);
  }

  // ── Date picker
  /// Lets the user pick a date and then a time for the planned start
  /// ([isStart] true) or end. Rejects a start after the end (or the reverse) with
  /// a warning, and recalculates the allocated hours when valid.
  Future<void> _pickDateTime({required bool isStart}) async {
    final init = (isStart ? _plannedStart : _plannedEnd) ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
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
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(init),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(
          colorScheme: Theme.of(ctx).colorScheme.copyWith(
            primary: primaryColor,
            onPrimary: Colors.white,
            onSurface: Theme.of(ctx).brightness == Brightness.dark
                ? Colors.white
                : Colors.black87,
            surface: Theme.of(ctx).brightness == Brightness.dark
                ? AppColors.cardDark
                : Colors.white,
          ),
          timePickerTheme: TimePickerThemeData(
            backgroundColor: Theme.of(ctx).brightness == Brightness.dark
                ? AppColors.cardDark
                : Colors.white,
            hourMinuteColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? primaryColor
                    : (Theme.of(ctx).brightness == Brightness.dark
                        ? AppColors.inputFillDark
                        : AppColors.inputFillLight)),
            hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? Colors.white
                    : (Theme.of(ctx).brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black87)),
            dialHandColor: primaryColor,
            dialBackgroundColor: Theme.of(ctx).brightness == Brightness.dark
                ? AppColors.inputFillDark
                : AppColors.inputFillLight,
            entryModeIconColor: primaryColor,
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
    if (time == null || !mounted) return;
    final dt =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (isStart) {
      if (_plannedEnd != null && dt.isAfter(_plannedEnd!)) {
        CustomSnackbar.showWarning(context, 'Planned start date must be before planned end date.');
        return;
      }
      setState(() => _plannedStart = dt);
    } else {
      if (_plannedStart != null && dt.isBefore(_plannedStart!)) {
        CustomSnackbar.showWarning(context, 'Planned end date must be after planned start date.');
        return;
      }
      setState(() => _plannedEnd = dt);
    }
    setState(() {
      _recalcHours();
    });
  }

  /// Sets the allocated hours to the planned start-to-end duration, when both
  /// dates are set and in order.
  void _recalcHours() {
    if (_plannedStart == null || _plannedEnd == null) return;
    if (_plannedEnd!.isBefore(_plannedStart!)) return;
    final diff  = _plannedEnd!.difference(_plannedStart!);
    final hours = diff.inMinutes / 60.0;
    // 2-decimal truncation is too coarse for short windows (e.g. a 5-minute
    // gap is 0.08333h, and "0.08" is what would actually get saved) —
    // format with enough precision to preserve the exact minute count.
    _hoursCtrl.text = hours % 1 == 0
        ? hours.toInt().toString()
        : _preciseHoursText(hours);
  }

  /// Formats [hours] with up to four decimals and no trailing zeros, so short
  /// durations keep their exact minute count.
  static String _preciseHoursText(double hours) {
    var text = hours.toStringAsFixed(4);
    while (text.endsWith('0')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    return text;
  }

  // ── Submit
  /// Validates the form and creates the task, then closes the screen with `true`.
  /// On failure the server's own error message is shown. In project-task mode
  /// the work is delegated to [_submitProjectTask].
  Future<void> _submit() async {
    if (!_canSubmit || _saving) return;
    if (!_formKey.currentState!.validate()) return;
    if (_plannedStart != null &&
        _plannedEnd != null &&
        _plannedEnd!.isBefore(_plannedStart!)) {
      CustomSnackbar.showWarning(
          context, 'Planned end date must be after planned start date.');
      return;
    }
    setState(() => _saving = true);
    final hours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    if (_projectTaskMode) return _submitProjectTask(hours);
    int? id;
    try {
      id = await _service.createTask(
        name:                _titleCtrl.text.trim(),
        projectId:           (_selectedProject!['id'] as num).toInt(),
        stageId:             _selectedStage != null
            ? (_selectedStage!['id'] as num).toInt()
            : null,
        assigneeIds:         _assigneeIds.toList(),
        plannedDateBegin:    _plannedStart,
        plannedDateEnd:      _plannedEnd,
        allocatedHours:      hours,
        tagIds:              _tagIds.toList(),
        partnerId:           _selectedCustomer != null
            ? (_selectedCustomer!['id'] as num).toInt()
            : null,
        underWarranty:       _underWarranty,
        worksheetTemplateId: _selectedWorksheet != null
            ? (_selectedWorksheet!['id'] as num).toInt()
            : null,
        description:         _descriptionCtrl.text.trim(),
        priority:            _priority,
      );
    } catch (e) {
      TaskService.lastCreateError = e.toString();
    } finally {
      // Always release the button, whatever happened above.
      if (mounted) setState(() => _saving = false);
    }
    if (!mounted) return;
    if (id != null) {
      CustomSnackbar.showSuccess(context, 'Task created successfully');
      Navigator.pop(context, true);
    } else {
      // Show the server's own reason (e.g. a missing right, a validation
      // rule) instead of a bare "failed" so the cause is actionable.
      final reason = TaskService.lastCreateError;
      CustomSnackbar.showError(
        context,
        reason == null || reason.isEmpty
            ? 'Failed to create task. Please try again.'
            : reason.split('\n').first,
      );
    }
  }

  /// Odoo 20 project-task mode: create the `project.task` and hand it back
  /// to the shift form that opened this screen.
  Future<void> _submitProjectTask(double hours) async {
    final project = _selectedProject!;
    final projectId = (project['id'] as num).toInt();
    final name = _titleCtrl.text.trim();
    final id = await _service.createOdoo20ProjectTask(
      name: name,
      projectId: projectId,
      stageId: _selectedStage != null
          ? (_selectedStage!['id'] as num).toInt()
          : null,
      assigneeIds: _assigneeIds.toList(),
      partnerId: _selectedCustomer != null
          ? (_selectedCustomer!['id'] as num).toInt()
          : null,
      deadline: _plannedEnd,
      allocatedHours: hours,
      tagIds: _tagIds.toList(),
      description: _descriptionCtrl.text.trim(),
      priority: _priority,
      timesheetLines: _timesheetsAllowed
          ? [for (final l in _timesheetLines) l.toVals(projectId: projectId)]
          : const [],
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (id == null) {
      final reason = TaskService.lastCreateError;
      CustomSnackbar.showError(
        context,
        reason == null || reason.isEmpty
            ? 'Failed to create task. Please try again.'
            : reason.split('\n').first,
      );
      return;
    }
    CustomSnackbar.showSuccess(context, 'Task created successfully');
    Navigator.pop(context, {
      'id': id,
      'name': name,
      'project_id': [projectId, project['name']?.toString() ?? ''],
    });
  }

  /// ── Build

  /// Builds the form (General, Information, Description, Schedule and, in
  /// project-task mode, Timesheets sections) with a pinned Create button. A back
  /// gesture goes through [_maybeLeave], and tapping outside a field closes any
  /// open overlay.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg     = isDark ? Colors.grey[900]! : const Color(0xFFF3F3F3);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        _removeAllOverlays();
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
          title: Text('Create Task',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87)
          ),
        ),
        body: SafeArea(top: false, child: _loadingMeta
            ? const Center(
                child: MoboLoader(color: primaryColor))
            : Column(
                children: [
                  Expanded(
                    child: Form(
                      key: _formKey,
                      child: ListView(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                        children: [
                    MoboSectionCard(
                      isDark: isDark,
                      title: 'General',
                      children: [
                        MoboFormField(
                          label: 'Name',
                          isRequired: true,
                          isDark: isDark,
                          controller: _titleCtrl,
                          hintText: 'Enter task name',
                        ),
                        const SizedBox(height: 16),
                        MoboSearchDropdownField<Map<String, dynamic>>(
                          label: 'Project',
                          isRequired: true,
                          isDark: isDark,
                          items: _projects,
                          selectedItem: _selectedProject,
                          displayText: (item) =>
                              item['name']?.toString() ?? '',
                          onChanged: (item) {
                            setState(() => _selectedProject = item);
                            _loadStagesForProject(item != null
                                ? (item['id'] as num).toInt()
                                : null);
                          },
                          hintText: 'Search project...',
                        ),
                        if (_selectedProject != null ||
                            _selectedStage != null) ...[
                          const SizedBox(height: 16),
                          MoboSearchDropdownField<Map<String, dynamic>>(
                            label: 'Status',
                            isDark: isDark,
                            items: _stages,
                            selectedItem: _selectedStage,
                            displayText: (item) =>
                                item['name']?.toString() ?? '',
                            onChanged: (item) =>
                                setState(() => _selectedStage = item),
                            hintText: 'Search status...',
                            selectedBadgeBuilder: (item) =>
                                TaskStatusColors.buildBadge(
                                    item['name']?.toString() ?? ''),
                          ),
                        ],
                        const SizedBox(height: 16),
                        MultiSelectTagsDropdown(
                          label: 'Assigned to',
                          isRequired: !_projectTaskMode,
                          isDark: isDark,
                          title: 'Select Assignees',
                          hintText: 'Select assignees...',
                          items: _users,
                          initialValue: _users
                              .where((u) => _assigneeIds
                                  .contains((u['id'] as num).toInt()))
                              .toList(),
                          onSelectionChanged: (items) => setState(() {
                            _assigneeIds
                              ..clear()
                              ..addAll(items
                                  .map((i) => (i['id'] as num).toInt()));
                          }),
                        ),
                        const SizedBox(height: 16),
                        _labeled(
                            isDark,
                            'Customer',
                            CustomerTypeaheadField(
                              selectedCustomer: _selectedCustomer,
                              isDark: isDark,
                              onChanged: (customer) {
                                setState(() {
                                  _selectedCustomer = customer;
                                  if (customer == null) {
                                    _phoneCtrl.clear();
                                  } else {
                                    // Odoo returns `false` (not null) for an
                                    // empty phone field — only a real String
                                    // should ever reach the text field.
                                    final phone = customer['phone'];
                                    _phoneCtrl.text =
                                        phone is String ? phone : '';
                                  }
                                });
                              },
                            ),
                            isRequired: !_projectTaskMode),
                      ],
                    ),
                    const SizedBox(height: 16),

                    MoboSectionCard(
                      isDark: isDark,
                      title: 'Information',
                      children: [
                        _labeled(isDark, 'Priority', _priorityStars(isDark)),
                        if (_showWorksheetSection) ...[
                          const SizedBox(height: 16),
                          MoboSearchDropdownField<Map<String, dynamic>>(
                            label: 'Worksheet Template',
                            isDark: isDark,
                            items: _worksheets,
                            selectedItem: _selectedWorksheet,
                            displayText: (item) =>
                                item['name']?.toString() ?? '',
                            onChanged: (item) =>
                                setState(() => _selectedWorksheet = item),
                            hintText: 'Search worksheet...',
                          ),
                        ],
                        if (!_projectTaskMode) ...[
                          const SizedBox(height: 16),
                          MoboFormField(
                            label: 'Contact Number',
                            isDark: isDark,
                            controller: _phoneCtrl,
                            hintText: 'Phone number',
                            keyboardType: TextInputType.phone,
                          ),
                        ],
                        const SizedBox(height: 16),
                        MultiSelectTagsDropdown(
                          label: 'Tags',
                          isDark: isDark,
                          title: 'Select Tags',
                          hintText: 'Select tags...',
                          items: _tags,
                          initialValue: _tags
                              .where((t) =>
                                  _tagIds.contains((t['id'] as num).toInt()))
                              .toList(),
                          onSelectionChanged: (items) => setState(() {
                            _tagIds
                              ..clear()
                              ..addAll(
                                  items.map((i) => (i['id'] as num).toInt()));
                          }),
                        ),
                        if (_showWarrantySection) ...[
                          const SizedBox(height: 16),
                          MoboBoolField(
                            label: 'Under Warranty',
                            value: _underWarranty,
                            isDark: isDark,
                            onChanged: (v) =>
                                setState(() => _underWarranty = v),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 16),

                    MoboSectionCard(
                      isDark: isDark,
                      title: 'Description',
                      children: [
                        MoboFormField(
                          label: 'Description',
                          isDark: isDark,
                          controller: _descriptionCtrl,
                          hintText: 'Enter task description here...',
                          maxLines: 6,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    MoboSectionCard(
                      isDark: isDark,
                      title: 'Schedule',
                      children: [
                        // A plain Odoo 20 task has a Deadline, no planned
                        // start (web form).
                        if (!_projectTaskMode) ...[
                          MoboSelectorField(
                            label: 'Planned Start',
                            isDark: isDark,
                            prefixIcon: HugeIcons.strokeRoundedCalendar03,
                            displayValue: _plannedStart == null
                                ? null
                                : _formatDateTime(_plannedStart!),
                            hintText: 'Select date & time',
                            onTap: () => _pickDateTime(isStart: true),
                          ),
                          const SizedBox(height: 16),
                        ],
                        MoboSelectorField(
                          label: _projectTaskMode ? 'Deadline' : 'Planned End',
                          isDark: isDark,
                          prefixIcon: HugeIcons.strokeRoundedCalendar03,
                          displayValue: _plannedEnd == null
                              ? null
                              : _formatDateTime(_plannedEnd!),
                          hintText: 'Select date & time',
                          onTap: () => _pickDateTime(isStart: false),
                        ),
                        const SizedBox(height: 16),
                        MoboSelectorField(
                          label: 'Allocated Time (hrs)',
                          isDark: isDark,
                          displayValue:
                              (double.tryParse(_hoursCtrl.text.trim()) ?? 0) > 0
                                  ? _formattedAllocatedHours
                                  : null,
                          hintText: '0.00',
                          onTap: _pickAllocatedHours,
                        ),
                      ],
                    ),
                    if (_projectTaskMode && _timesheetsAllowed) ...[
                      const SizedBox(height: 16),
                      _timesheetsSection(isDark),
                    ],
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ),
                  PinnedActionBar(child: _createButton(isDark)),
                ],
              )),
      ),
      ),
    );
  }


  /// Odoo 20 project-task mode: the task's Timesheets (web: the task form's
  /// Timesheets tab -- Date, Employee, Description, Time Spent). Saved
  /// together with the task.
  Widget _timesheetsSection(bool isDark) {
    final muted = isDark ? Colors.white54 : Colors.black45;
    final total = _timesheetLines.fold<double>(0, (sum, l) => sum + l.hours);
    final allocated = double.tryParse(_hoursCtrl.text.trim()) ?? 0;

    return MoboSectionCard(
      isDark: isDark,
      title: 'Timesheets',
      children: [
        if (_timesheetLines.isEmpty)
          Text(
            'No time recorded yet.',
            style: TextStyle(
              fontSize: 13,
              fontStyle: FontStyle.italic,
              color: muted,
            ),
          )
        else ...[
          for (var i = 0; i < _timesheetLines.length; i++)
            _timesheetRow(i, isDark),
          Padding(
            padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Time Spent',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ),
                Text(
                  allocated > 0
                      ? '${_hoursLabel(total)} of ${_hoursLabel(allocated)}'
                      : _hoursLabel(total),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: allocated > 0 && total > allocated
                        ? AppColors.error
                        : (isDark ? Colors.white : Colors.black87),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 44,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: primaryColor,
              side: const BorderSide(color: primaryColor, width: 1.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _addTimesheetLine,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text(
              'Add a line',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  /// Builds the card of the pending timesheet line at [index]: tap to edit, with
  /// a remove button.
  Widget _timesheetRow(int index, bool isDark) {
    final line = _timesheetLines[index];
    final details = [
      line.dateLabel,
      if (line.description.isNotEmpty) line.description,
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.inputFill(isDark),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _editTimesheetLine(index),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        line.employeeName.isNotEmpty
                            ? line.employeeName
                            : 'Your employee',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        details,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  line.durationLabel,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: primaryColor,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove',
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                  onPressed: () =>
                      setState(() => _timesheetLines.removeAt(index)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "2h 30m", like every other duration in the app.
  static String _hoursLabel(double hours) {
    final minutes = (hours * 60).round();
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  /// Builds the tappable priority stars; tapping the last filled star clears the
  /// priority.
  Widget _priorityStars(bool isDark) {
    return Row(
      children: List.generate(_maxPriority, (i) {
        final filled = i < _priority;
        return GestureDetector(
          onTap: () =>
              setState(() => _priority = (i + 1 == _priority) ? 0 : i + 1),
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              filled ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 28,
              color: filled
                  ? const Color(0xFFFFB800)
                  : (isDark ? Colors.white30 : Colors.black26),
            ),
          ),
        );
      }),
    );
  }


  /// Opens the duration picker and stores the chosen hours as allocated time.
  Future<void> _pickAllocatedHours() async {
    final currentHours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final hours = await DurationPickerSheet.pickHours(
      context,
      initialHours: currentHours,
    );
    if (hours != null) {
      setState(() => _hoursCtrl.text =
          hours == hours.truncate() ? hours.toInt().toString() : hours.toString());
    }
  }

  /// Allocated time as `Xh Ym`, or `0.00` when empty.
  String get _formattedAllocatedHours {
    final hours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final totalMinutes = (hours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    if (h == 0 && m == 0) return '0.00';
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }



  /// Inactive submit fill: #BDBDBD (grey[700] in dark), white label.
  Color _disabledFill(bool isDark) =>
      isDark ? Colors.grey[700]! : const Color(0xFFBDBDBD);

  /// Builds the Create Task button: grey while the form is incomplete, brand
  /// colour when ready or saving, with a loading label while saving.
  Widget _createButton(bool isDark) {
    final enabled = _canSubmit && !_saving;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: double.infinity,
      height: 48,
      decoration: BoxDecoration(
        // Mobo while saving too: grey only means "form not complete".
        color: (enabled || _saving) ? primaryColor : _disabledFill(isDark),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? _submit : null,
          child: Center(
            child: _saving
                ? const ButtonLoading(label: 'Creating...')
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // The line-style "add" icon the Event app's Create button
                      // uses (its calendar-add), here the task-add one.
                      const HugeIcon(
                        icon: HugeIcons.strokeRoundedTaskAdd01,
                        color: Colors.white,
                        size: 25,
                      ),
                      const SizedBox(width: 8),
                      const Text('Create Task',
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.white)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  /// Wraps [child] with a small label above it, adding a red asterisk when
  /// [isRequired].
  Widget _labeled(bool isDark, String label, Widget child, {bool isRequired = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: label,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: isDark ? Colors.white60 : Colors.black54),
              children: isRequired
                  ? const [TextSpan(text: ' *', style: TextStyle(color: AppColors.error))]
                  : null,
            ),
          ),
          const SizedBox(height: 6),
          child,
        ],
      );

  /// Rounded, filled decoration shared by input-like containers.
  BoxDecoration _fieldDeco(bool isDark) => BoxDecoration(
        color: AppColors.inputFill(isDark),
        borderRadius: BorderRadius.circular(10),
      );

  /// Colour associated with the stage called [name].
  Color _stageColor(String name) => TaskStatusColors.forStage(name);

  /// Formats [dt] as `dd/MM/yyyy  HH:mm`.
  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/'
        '${dt.month.toString().padLeft(2, '0')}/'
        '${dt.year}  '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}

/// Searchable checkbox list for choosing several tags, with Cancel and Add
/// buttons. Not currently used by the form, which relies on
/// `MultiSelectTagsDropdown`.
class _TagCheckboxPanel extends StatefulWidget {
  /// Whether the dark theme is active.
  final bool isDark;
  /// All selectable tags (`{id, name}` maps).
  final List<Map<String, dynamic>> allTags;
  /// Ids checked when the panel opens.
  final Set<int> initialSelected;
  /// Called with the checked ids when the user taps Add.
  final ValueChanged<Set<int>> onAdd;
  /// Called when the user taps Cancel.
  final VoidCallback onCancel;

  const _TagCheckboxPanel({
    required this.isDark,
    required this.allTags,
    required this.initialSelected,
    required this.onAdd,
    required this.onCancel,
  });

  @override
  State<_TagCheckboxPanel> createState() => _TagCheckboxPanelState();
}

/// State for [_TagCheckboxPanel]: holds the pending selection and the filtered list.
class _TagCheckboxPanelState extends State<_TagCheckboxPanel> {
  /// Ids currently checked but not yet confirmed with Add.
  late Set<int> _pending;
  /// Entries matching the current search text.
  late List<Map<String, dynamic>> _filtered;
  /// Controller of the search box.
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _pending  = Set<int>.from(widget.initialSelected);
    _filtered = List.from(widget.allTags);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Narrows the list to the entries whose name contains [q], ignoring case.
  void _filter(String q) => setState(() {
        _filtered = q.trim().isEmpty
            ? List.from(widget.allTags)
            : widget.allTags
                .where((t) => (t['name']?.toString() ?? '')
                    .toLowerCase()
                    .contains(q.toLowerCase()))
                .toList();
      });

  /// Builds the search box, the scrollable checkbox list and the Cancel / Add row.
  @override
  Widget build(BuildContext context) {
    final isDark  = widget.isDark;
    final cardBg  = isDark ? AppColors.popupDark : Colors.white;
    final divClr  = isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.07);
    final textClr = isDark ? Colors.white : Colors.black87;
    final hintClr = isDark ? Colors.white38 : Colors.black38;

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Search
          Container(
            color: cardBg,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              style: TextStyle(fontSize: 13, color: textClr),
              decoration: InputDecoration(
                hintText: 'Search tags...',
                hintStyle: TextStyle(fontSize: 13, color: hintClr),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 16, color: hintClr),
                filled: true,
                fillColor: isDark
                    ? AppColors.inputFillDark
                    : AppColors.inputFillLight,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none),
              ),
              onChanged: _filter,
            ),
          ),
          Divider(height: 1, thickness: 1, color: divClr),

          // Fixed-height scrollable list
          SizedBox(
            height: 210,
            child: _filtered.isEmpty
                ? Center(
                    child: Text('No tags found',
                        style: TextStyle(fontSize: 13, color: hintClr)))
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _filtered.length,
                    itemBuilder: (_, i) {
                      final id      = (_filtered[i]['id'] as num).toInt();
                      final name    = _filtered[i]['name']?.toString() ?? '';
                      final checked = _pending.contains(id);
                      return InkWell(
                        onTap: () => setState(() => checked
                            ? _pending.remove(id)
                            : _pending.add(id)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              MoboCheckbox(
                                value: checked,
                                onChanged: (_) => setState(() => checked
                                    ? _pending.remove(id)
                                    : _pending.add(id)),
                                size: 20,
                                radius: 5,
                                borderWidth: 1.5,
                                uncheckedBorderColor: hintClr,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(name,
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: checked
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: textClr)),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),

          Divider(height: 1, thickness: 1, color: divClr),

          // Cancel / Add buttons
          Container(
            color: cardBg,
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: widget.onCancel,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text('Cancel',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: hintClr)),
                    ),
                  ),
                ),
                Container(width: 1, height: 44, color: divClr),
                Expanded(
                  child: InkWell(
                    onTap: () => widget.onAdd(Set.from(_pending)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        _pending.isEmpty
                            ? 'Add'
                            : 'Add (${_pending.length})',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: primaryColor),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Searchable checkbox list for choosing several assignees, with Cancel and Add
/// buttons. Not currently used by the form, which relies on
/// `MultiSelectTagsDropdown`.
class _AssigneeCheckboxPanel extends StatefulWidget {
  /// Whether the dark theme is active.
  final bool isDark;
  /// All selectable users (`{id, name}` maps).
  final List<Map<String, dynamic>> allUsers;
  /// Ids checked when the panel opens.
  final Set<int> initialSelected;
  /// Called with the checked ids when the user taps Add.
  final ValueChanged<Set<int>> onAdd;
  /// Called when the user taps Cancel.
  final VoidCallback onCancel;

  const _AssigneeCheckboxPanel({
    required this.isDark,
    required this.allUsers,
    required this.initialSelected,
    required this.onAdd,
    required this.onCancel,
  });

  @override
  State<_AssigneeCheckboxPanel> createState() => _AssigneeCheckboxPanelState();
}

/// State for [_AssigneeCheckboxPanel]: holds the pending selection and the
/// filtered list.
class _AssigneeCheckboxPanelState extends State<_AssigneeCheckboxPanel> {
  /// Ids currently checked but not yet confirmed with Add.
  late Set<int> _pending;
  /// Entries matching the current search text.
  late List<Map<String, dynamic>> _filtered;
  /// Controller of the search box.
  final _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _pending  = Set<int>.from(widget.initialSelected);
    _filtered = List.from(widget.allUsers);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Narrows the list to the users whose name contains [q], ignoring case.
  void _filter(String q) => setState(() {
        _filtered = q.trim().isEmpty
            ? List.from(widget.allUsers)
            : widget.allUsers
                .where((u) => (u['name']?.toString() ?? '')
                    .toLowerCase()
                    .contains(q.toLowerCase()))
                .toList();
      });

  /// Builds the search box, the scrollable checkbox list (with avatar initials) and
  /// the Cancel / Add row.
  @override
  Widget build(BuildContext context) {
    final isDark  = widget.isDark;
    final cardBg  = isDark ? AppColors.popupDark : Colors.white;
    final divClr  = isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.07);
    final textClr = isDark ? Colors.white : Colors.black87;
    final hintClr = isDark ? Colors.white38 : Colors.black38;

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Search bar
          Container(
            color: cardBg,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: TextField(
              controller: _searchCtrl,
              style: TextStyle(fontSize: 13, color: textClr),
              decoration: InputDecoration(
                hintText: 'Search assignees...',
                hintStyle: TextStyle(fontSize: 13, color: hintClr),
                prefixIcon: Icon(Icons.search_rounded, size: 16, color: hintClr),
                filled: true,
                fillColor: isDark
                    ? AppColors.inputFillDark
                    : AppColors.inputFillLight,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none),
              ),
              onChanged: _filter,
            ),
          ),
          Divider(height: 1, thickness: 1, color: divClr),

          // Fixed-height scrollable list
          SizedBox(
            height: 210,
            child: _filtered.isEmpty
                ? Center(
                    child: Text('No users found',
                        style: TextStyle(fontSize: 13, color: hintClr)))
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _filtered.length,
                    itemBuilder: (_, i) {
                      final id      = (_filtered[i]['id'] as num).toInt();
                      final name    = _filtered[i]['name']?.toString() ?? '';
                      final checked = _pending.contains(id);
                      return InkWell(
                        onTap: () => setState(() =>
                            checked ? _pending.remove(id) : _pending.add(id)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              MoboCheckbox(
                                value: checked,
                                onChanged: (_) => setState(() => checked
                                    ? _pending.remove(id)
                                    : _pending.add(id)),
                                size: 20,
                                radius: 5,
                                borderWidth: 1.5,
                                uncheckedBorderColor: hintClr,
                              ),
                              const SizedBox(width: 12),
                              CircleAvatar(
                                radius: 13,
                                backgroundColor:
                                    primaryColor.withValues(alpha: 0.13),
                                child: Text(
                                  name.isNotEmpty
                                      ? name[0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: primaryColor),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(name,
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: checked
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                        color: textClr)),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),

          Divider(height: 1, thickness: 1, color: divClr),

          // Cancel / Add buttons
          Container(
            color: cardBg,
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: widget.onCancel,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text('Cancel',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: hintClr)),
                    ),
                  ),
                ),
                Container(width: 1, height: 44, color: divClr),
                Expanded(
                  child: InkWell(
                    onTap: () => widget.onAdd(Set.from(_pending)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(
                        _pending.isEmpty ? 'Add' : 'Add (${_pending.length})',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: primaryColor),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
