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

import '../model/task_model.dart';
import '../services/task_service.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/duration_picker_sheet.dart';
import 'package:mobo_feild_service/shared/widgets/pickers/customer_typeahead_field.dart';
import 'package:mobo_feild_service/shared/widgets/dialogs/confirm_discard_dialog.dart';

/// Converts Odoo HTML into plain text for the description field: block tags
/// become line breaks (list items get a bullet), other tags are removed, basic
/// entities are decoded and runs of blank lines are collapsed.
String _stripHtml(String html) {
  var text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?p[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?div[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?li[^>]*>', caseSensitive: false), '\n• ')
      .replaceAll(RegExp(r'</?(?:ul|ol)[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');

  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");

  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Form for editing an existing Field Service task.
///
/// Pops with the updated [TaskModel] after a successful save so the caller can
/// refresh without reloading.
class EditTaskScreen extends StatefulWidget {
  /// The task being edited; also the source of the initial form values.
  final TaskModel task;

  /// Tests: a fake instead of the live server.
  final TaskService? service;
  const EditTaskScreen({super.key, required this.task, this.service});

  @override
  State<EditTaskScreen> createState() => _EditTaskScreenState();
}

/// State for [EditTaskScreen]: holds the form values, the option lists loaded
/// from Odoo and the overlay pickers.
class _EditTaskScreenState extends State<EditTaskScreen> {
  /// Service used for every Odoo call made by this form.
  late final _service = widget.service ?? TaskService();
  /// Key of the form, used to run field validators on submit.
  final _formKey    = GlobalKey<FormState>();
  /// Scroll controller of the form list.
  final _scrollCtrl = ScrollController();

  /// Plain text fields
  final _titleCtrl = TextEditingController();
  /// Allocated hours as decimal text; empty when none are allocated.
  final _hoursCtrl = TextEditingController();
  /// Contact number; filled from the task's customer or a newly picked one.
  final _phoneCtrl = TextEditingController();
  /// Task description as plain text (the record holds HTML).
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
  /// Planned start, or null when not scheduled.
  DateTime? _plannedStart;
  /// Planned end, or null when not scheduled.
  DateTime? _plannedEnd;
  /// Whether the task is flagged as under warranty.
  bool      _underWarranty = false;

  /// FSM feature flags — false until confirmed by Odoo settings fetch
  bool _showWorksheetSection = false;
  /// Whether the "Under Warranty" switch is offered.
  bool _showWarrantySection  = false;

  /// Whether the option lists are still loading (shows a loader instead of the form).
  bool _loadingMeta = true;
  /// Whether the task is being saved (shows progress on the Save button).
  bool _saving      = false;

  /// What the form showed once it had been filled in from the task, or null
  /// while it is still loading (a loader is shown then -- nothing can have
  /// been edited).
  ///
  /// Changes are measured against this, not against the task record: the
  /// form shows several values differently from how the record holds them --
  /// the description as text (the record has HTML, `<p>...</p>`), the
  /// priority within what this Odoo version allows, and the project, customer
  /// and stage only once they have loaded. Compared with the record, a task
  /// with a description, or a back press before the stage arrived, counted as
  /// "changed" and asked to discard edits nobody had made.
  Map<String, Object?>? _initialValues;

  /// Returns the `id` of the option map [m] as an int, or null when absent.
  static int? _idOf(Map<String, dynamic>? m) => (m?['id'] as num?)?.toInt();

  /// Joins [ids] in ascending order into a comparable string.
  static String _idList(Set<int> ids) => (ids.toList()..sort()).join(',');

  /// Everything the user can edit on this form, as comparable values.
  Map<String, Object?> _formValues() => {
    'name': _titleCtrl.text.trim(),
    'project': _idOf(_selectedProject),
    'stage': _idOf(_selectedStage),
    'assignees': _idList(_assigneeIds),
    'tags': _idList(_tagIds),
    'customer': _idOf(_selectedCustomer),
    'phone': _phoneCtrl.text.trim(),
    'warranty': _showWarrantySection ? _underWarranty : null,
    'priority': _priority,
    'worksheet': _showWorksheetSection ? _idOf(_selectedWorksheet) : null,
    'start': _plannedStart?.toIso8601String(),
    'end': _plannedEnd?.toIso8601String(),
    'hours': double.tryParse(_hoursCtrl.text.trim()) ?? 0.0,
    'description': _descriptionCtrl.text.trim(),
  };

  /// True once the user has changed something on the form.
  bool get _hasChanges {
    final initial = _initialValues;
    if (initial == null) return false;
    final now = _formValues();
    return now.keys.any((k) => now[k] != initial[k]);
  }

  /// Whether Save is enabled: title, project, customer and at least one assignee
  /// are set and something has changed.
  bool get _canSubmit =>
      _titleCtrl.text.trim().isNotEmpty &&
      _selectedProject != null &&
      _selectedCustomer != null &&
      _assigneeIds.isNotEmpty &&
      _hasChanges;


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

  /// Assignee / Tag links
  final _assigneeLink = LayerLink();
  final _tagLink      = LayerLink();
  OverlayEntry? _assigneeOverlay;
  OverlayEntry? _tagOverlay;
  final _tagFocus = FocusNode();

  // ── Init state
  @override
  void initState() {
    super.initState();
    _titleCtrl.text = widget.task.name;
    _descriptionCtrl.text = _stripHtml(widget.task.description);
    _hoursCtrl.text = widget.task.allocatedHours > 0 ? widget.task.allocatedHours.toString() : '';
    _plannedStart = widget.task.plannedDateBegin;
    _plannedEnd = widget.task.plannedDateEnd;
    _underWarranty = widget.task.underWarranty;
    _priority = widget.task.priority;
    _assigneeIds.addAll(widget.task.assigneeIds);
    _tagIds.addAll(widget.task.tagIds);

    // Initial setup for controller listeners
    _titleCtrl.addListener(_rebuild);
    _projectCtrl.addListener(_rebuild);
    _hoursCtrl.addListener(_rebuild);
    _phoneCtrl.addListener(_rebuild);
    _descriptionCtrl.addListener(_rebuild);

    // Setup focus node behaviors
    _projectFocus.addListener(() {
      if (!_projectFocus.hasFocus) {
        _projectOverlay?.remove();
        _projectOverlay = null;
      }
    });
    _stageFocus.addListener(() {
      if (!_stageFocus.hasFocus) {
        _stageOverlay?.remove();
        _stageOverlay = null;
      }
    });
    _worksheetFocus.addListener(() {
      if (!_worksheetFocus.hasFocus) {
        _worksheetOverlay?.remove();
        _worksheetOverlay = null;
      }
    });
    _loadMeta();
  }

  @override
  void dispose() {
    _removeAllOverlays();
    _titleCtrl.removeListener(_rebuild);
    _projectCtrl.removeListener(_rebuild);
    _hoursCtrl.removeListener(_rebuild);
    _phoneCtrl.removeListener(_rebuild);
    _descriptionCtrl.removeListener(_rebuild);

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

  /// Rebuilds the form; used as a text listener so the Save button state follows
  /// the fields.
  void _rebuild() => setState(() {});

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

  /// Removes every open suggestion overlay.
  void _removeAllOverlays() {
    _projectOverlay?.remove();   _projectOverlay  = null;
    _stageOverlay?.remove();     _stageOverlay    = null;
    _worksheetOverlay?.remove(); _worksheetOverlay = null;
    _assigneeOverlay?.remove();  _assigneeOverlay = null;
    _tagOverlay?.remove();       _tagOverlay      = null;
  }

  /// ── Load meta ──────────────────────────────────────────────────────────────

  /// Loads the option lists and Field Service settings, pre-selects the task's
  /// project, worksheet template and customer, and records the form's initial
  /// values. The stages are fetched afterwards so the form shows straight away;
  /// the task's own stage is then selected without counting as an edit.
  Future<void> _loadMeta() async {
    final results = await Future.wait([
      _service.fetchProjects(),
      _service.fetchWorksheetTemplates(),
      _service.fetchUsers(),
      _service.fetchTags(),
      _service.fetchFsmSettings(),
      _service.maxPriorityForServer(),
    ]);
    if (!mounted) return;
    final fsmSettings = results[4] as ({bool worksheetEnabled, bool warrantyEnabled});
    final projects   = results[0] as List<Map<String, dynamic>>;
    final worksheets = results[1] as List<Map<String, dynamic>>;

    // Populate all selections synchronously in the same setState that clears
    // the loading flag — this prevents a frame where _selectedProject is null
    // (causing the Status field to vanish momentarily after the spinner goes away).
    setState(() {
      _projects             = projects;
      _worksheets           = worksheets;
      _users                = results[2] as List<Map<String, dynamic>>;
      _tags                 = results[3] as List<Map<String, dynamic>>;
      _showWorksheetSection = fsmSettings.worksheetEnabled;
      _showWarrantySection  = fsmSettings.warrantyEnabled;
      _maxPriority          = results[5] as int;
      if (_priority > _maxPriority) _priority = _maxPriority;

      // Pre-populate project selection
      if (widget.task.projectId != null) {
        _selectedProject = _projects.firstWhere(
          (p) => (p['id'] as num).toInt() == widget.task.projectId,
          orElse: () => {'id': widget.task.projectId, 'name': widget.task.projectName},
        );
        _projectCtrl.text = _selectedProject!['name']?.toString() ?? '';
      }

      // Pre-populate worksheet selection
      if (widget.task.worksheetTemplateId != null) {
        final match = worksheets.firstWhere(
          (w) => (w['id'] as num).toInt() == widget.task.worksheetTemplateId,
          orElse: () => {
            'id': widget.task.worksheetTemplateId,
            'name': widget.task.worksheetTemplateName,
          },
        );
        _selectedWorksheet = match;
        _worksheetCtrl.text = match['name']?.toString() ?? '';
      }

      // Pre-populate customer selection
      if (widget.task.partnerId != null) {
        _selectedCustomer = {
          'id': widget.task.partnerId,
          'name': widget.task.partnerName,
        };
        _phoneCtrl.text = widget.task.partnerPhone;
      }

      _loadingMeta = false;
      // The form as it opens: what "no changes" means from here on.
      _initialValues = _formValues();
    });

    // Load stages asynchronously — the form is already visible at this point;
    // the Status dropdown renders immediately with the pre-populated stage name
    // (via _selectedStage) once stages arrive.
    if (widget.task.projectId != null) {
      final stages = await _service.fetchStageObjects(projectId: widget.task.projectId);
      if (!mounted) return;
      // The user picked another project meanwhile: its own stages apply.
      if (_idOf(_selectedProject) != widget.task.projectId) return;
      setState(() {
        _stages = stages;
        if (widget.task.stageId != null) {
          final matchedStage = _stages.firstWhere(
            (s) => (s['id'] as num).toInt() == widget.task.stageId,
            orElse: () => {'id': widget.task.stageId, 'name': widget.task.stageName},
          );
          _selectedStage = matchedStage;
          _stageCtrl.text = matchedStage['name']?.toString() ?? '';
        }
        // The task's stage arriving is not an edit.
        _initialValues?['stage'] = _idOf(_selectedStage);
      });
    }
  }

  /// Loads the stages of [projectId], keeping the current stage if it still
  /// exists and otherwise selecting the first one. With a null project the stage
  /// list and selection are cleared.
  Future<void> _loadStagesForProject(int? projectId) async {
    if (projectId == null) {
      setState(() {
        _stages = [];
        _selectedStage = null;
        _stageCtrl.clear();
      });
      return;
    }
    final stages = await _service.fetchStageObjects(projectId: projectId);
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

  /// Formats [dt] as `dd/MM/yyyy  HH:mm`.
  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/'
        '${dt.month.toString().padLeft(2, '0')}/'
        '${dt.year}  '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }

  /// ── Submit ─────────────────────────────────────────────────────────────────

  /// Validates the form and saves the task. On success it shows a message and
  /// pops with a copy of the task updated from the form values; on failure the
  /// server's error message is shown.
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

    final errorMsg = await _service.updateTask(
      taskId:              widget.task.id,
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
      phone:               _phoneCtrl.text.trim(),
      underWarranty:          _showWarrantySection ? _underWarranty : null,
      worksheetTemplateId:    _showWorksheetSection && _selectedWorksheet != null
          ? (_selectedWorksheet!['id'] as num).toInt()
          : null,
      clearWorksheetTemplate: _showWorksheetSection &&
          _selectedWorksheet == null &&
          widget.task.worksheetTemplateId != null,
      description:         _descriptionCtrl.text.trim(),
      priority:            _priority,
    );
    
    if (!mounted) return;
    setState(() => _saving = false);
    if (errorMsg == null) {
      CustomSnackbar.showSuccess(context, 'Task updated successfully');
      
      /// Reduces a date value to its `YYYY-MM-DD` part.
      String parseOdooDt(dynamic v) {
        if (v == null) return '';
        final s = v.toString();
        return s.length >= 10 ? s.substring(0, 10) : s;
      }

      /// Formats [dt] for display, e.g. `Nov 6, 2026  9:30 AM`.
      String fmt12(DateTime dt) {
        final months = ['Jan','Feb','Mar','Apr','May','Jun',
                        'Jul','Aug','Sep','Oct','Nov','Dec'];
        final date   = '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
        final h      = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
        final m      = dt.minute.toString().padLeft(2, '0');
        final period = dt.hour < 12 ? 'AM' : 'PM';
        return '$date  $h:$m $period';
      }

      final currentAssigneeNames = _users
          .where((u) => _assigneeIds.contains((u['id'] as num).toInt()))
          .map((u) => u['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      final currentTagNames = _tags
          .where((t) => _tagIds.contains((t['id'] as num).toInt()))
          .map((t) => t['name']?.toString() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();

      final updatedTask = widget.task.copyWith(
        name:                _titleCtrl.text.trim(),
        projectName:         _selectedProject?['name']?.toString() ?? widget.task.projectName,
        stageName:           _selectedStage?['name']?.toString() ?? widget.task.stageName,
        assigneeName:        currentAssigneeNames.isNotEmpty ? currentAssigneeNames.join(', ') : widget.task.assigneeName,
        partnerName:         _selectedCustomer?['name'] is String ? _selectedCustomer!['name'] as String : widget.task.partnerName,
        partnerStreet:       _selectedCustomer?['street'] is String ? _selectedCustomer!['street'] as String : widget.task.partnerStreet,
        partnerCity:         _selectedCustomer?['city'] is String ? _selectedCustomer!['city'] as String : widget.task.partnerCity,
        partnerCountry:      _selectedCustomer?['country_id'] is List 
            ? (_selectedCustomer!['country_id'] as List)[1].toString()
            : widget.task.partnerCountry,
        partnerPhone:        _phoneCtrl.text.trim(),
        scheduledStart:      _plannedStart != null ? fmt12(_plannedStart!) : '',
        scheduledEnd:        _plannedEnd != null ? fmt12(_plannedEnd!) : '',
        deadline:            _plannedEnd != null ? parseOdooDt(_plannedEnd) : '',
        priority:            _priority,
        description:         _descriptionCtrl.text.trim(),
        allocatedHours:      hours,
        remainingHours:      hours - widget.task.totalHoursSpent,
        underWarranty:       _showWarrantySection ? _underWarranty : widget.task.underWarranty,
        worksheetTemplateId: _showWorksheetSection
            ? (_selectedWorksheet != null ? (_selectedWorksheet!['id'] as num).toInt() : null)
            : widget.task.worksheetTemplateId,
        worksheetTemplateName: _showWorksheetSection
            ? (_selectedWorksheet?['name']?.toString() ?? '')
            : widget.task.worksheetTemplateName,
        projectId:           _selectedProject != null ? (_selectedProject!['id'] as num).toInt() : widget.task.projectId,
        stageId:             _selectedStage != null ? (_selectedStage!['id'] as num).toInt() : widget.task.stageId,
        partnerId:           _selectedCustomer != null ? (_selectedCustomer!['id'] as num).toInt() : widget.task.partnerId,
        assigneeIds:         _assigneeIds.toList(),
        tagIds:              _tagIds.toList(),
        tagNames:            currentTagNames.isNotEmpty ? currentTagNames.join(', ') : widget.task.tagNames,
        plannedDateBegin:    _plannedStart,
        plannedDateEnd:      _plannedEnd,
      );

      Navigator.pop(context, updatedTask);
    } else {
      CustomSnackbar.showError(context, errorMsg);
    }
  }

  /// ── Build ──────────────────────────────────────────────────────────────────

  /// Builds the form (General, Information, Description and Schedule sections)
  /// with a pinned Save button. A back gesture goes through [_maybeLeave], and
  /// tapping outside a field closes any open overlay.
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
          title: Text('Edit Task',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87)),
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
                                isRequired: true,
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
                                          // Odoo returns `false` (not null) for
                                          // an empty phone field — only a real
                                          // String should ever reach the field.
                                          final phone = customer['phone'];
                                          _phoneCtrl.text =
                                              phone is String ? phone : '';
                                        }
                                      });
                                    },
                                  ),
                                  isRequired: true),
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
                              const SizedBox(height: 16),
                              MoboFormField(
                                label: 'Contact Number',
                                isDark: isDark,
                                controller: _phoneCtrl,
                                hintText: 'Phone number',
                                keyboardType: TextInputType.phone,
                              ),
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
                              MoboSelectorField(
                                label: 'Planned End',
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

  /// Wraps [child] with a small label above it, adding a red asterisk when
  /// [isRequired].
  Widget _labeled(bool isDark, String label, Widget child,
      {bool isRequired = false}) =>
      Column(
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
                  ? const [
                      TextSpan(
                          text: ' *',
                          style: TextStyle(color: AppColors.error))
                    ]
                  : null,
            ),
          ),
          const SizedBox(height: 6),
          child,
        ],
      );

  /// Opens the duration picker and stores the chosen hours as allocated time.
  Future<void> _pickAllocatedHours() async {
    final currentHours = double.tryParse(_hoursCtrl.text.trim()) ?? 0.0;
    final hours = await DurationPickerSheet.pickHours(
      context,
      initialHours: currentHours,
    );
    if (hours != null) {
      setState(() => _hoursCtrl.text = hours == hours.truncate()
          ? hours.toInt().toString()
          : hours.toString());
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

  /// Builds the Save Changes button, disabled until the form is valid and has
  /// changes, with a loading label while saving.
  Widget _createButton(bool isDark) {
    final enabled = _canSubmit;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        onPressed: enabled ? _submit : null,
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          disabledBackgroundColor:
              isDark ? Colors.grey[700]! : const Color(0xFFBDBDBD),
          disabledForegroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          elevation: 0,
        ),
        child: _saving
            ? const ButtonLoading(label: 'Saving...')
            : Text(
                'Save Changes',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
        ),
    );
  }

  /// ── Overlay implementation ──────────────────────────────────────────────────

  /// Shows a single-select dropdown list anchored to [link], closing any other
  /// overlay first. [onSelect] receives the tapped item, [overlayRef] receives the
  /// created entry, and [colorFn] optionally colours an item by its name.
  void _showSimpleOverlay({
    required LayerLink link,
    required void Function(OverlayEntry) overlayRef,
    required List<Map<String, dynamic>> items,
    required void Function(Map<String, dynamic>) onSelect,
    Color Function(String)? colorFn,
  }) {
    _removeAllOverlays();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlay = Overlay.of(context);

    final entry = OverlayEntry(
      builder: (context) => Positioned(
        width: link.leaderSize?.width ?? 200,
        child: CompositedTransformFollower(
          link: link,
          showWhenUnlinked: false,
          offset: const Offset(0, 52),
          child: Material(
            elevation: 8,
            color: isDark ? AppColors.popupDark : Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              constraints: const BoxConstraints(maxHeight: 220),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: isDark ? Colors.white10 : Colors.black12),
              ),
              child: items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text('No options found',
                          style: TextStyle(fontSize: 14, color: Colors.grey)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final item = items[i];
                        final name = item['name']?.toString() ?? '';
                        Color? tColor;
                        if (colorFn != null) tColor = colorFn(name);

                        return InkWell(
                          onTap: () => onSelect(item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            child: Text(
                              name,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: tColor ??
                                      (isDark ? Colors.white : Colors.black87)),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    overlayRef(entry);
  }

  /// Multi-select assignee checkbox overlay
  void _openAssigneeOverlay() {
    if (_assigneeOverlay != null) {
      _assigneeOverlay?.remove();
      _assigneeOverlay = null;
      return;
    }
    _removeAllOverlays();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlay = Overlay.of(context);

    final entry = OverlayEntry(
      builder: (context) => Positioned(
        width: _assigneeLink.leaderSize?.width ?? 200,
        child: CompositedTransformFollower(
          link: _assigneeLink,
          showWhenUnlinked: false,
          offset: const Offset(0, 52),
          child: Material(
            elevation: 8,
            color: isDark ? AppColors.popupDark : Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: StatefulBuilder(
              builder: (context, setOverlayState) => Container(
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: isDark ? Colors.white10 : Colors.black12),
                ),
                child: _users.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No users loaded',
                            style: TextStyle(fontSize: 14, color: Colors.grey)),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: _users.length,
                        itemBuilder: (context, i) {
                          final u    = _users[i];
                          final id   = (u['id'] as num).toInt();
                          final name = u['name']?.toString() ?? '';
                          final isSel = _assigneeIds.contains(id);

                          return InkWell(
                            onTap: () {
                              setState(() {
                                if (isSel) {
                                  _assigneeIds.remove(id);
                                } else {
                                  _assigneeIds.add(id);
                                }
                              });
                              setOverlayState(() {});
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: Checkbox(
                                      value: isSel,
                                      activeColor: primaryColor,
                                      onChanged: (v) {
                                        setState(() {
                                          if (isSel) {
                                            _assigneeIds.remove(id);
                                          } else {
                                            _assigneeIds.add(id);
                                          }
                                        });
                                        setOverlayState(() {});
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: isSel
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87),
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

    overlay.insert(entry);
    _assigneeOverlay = entry;
  }

  /// Multi-select tags checkbox overlay
  void _openTagOverlay() {
    if (_tagOverlay != null) {
      _tagOverlay?.remove();
      _tagOverlay = null;
      return;
    }
    _removeAllOverlays();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlay = Overlay.of(context);

    final entry = OverlayEntry(
      builder: (context) => Positioned(
        width: _tagLink.leaderSize?.width ?? 200,
        child: CompositedTransformFollower(
          link: _tagLink,
          showWhenUnlinked: false,
          offset: const Offset(0, 52),
          child: Material(
            elevation: 8,
            color: isDark ? AppColors.popupDark : Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: StatefulBuilder(
              builder: (context, setOverlayState) => Container(
                constraints: const BoxConstraints(maxHeight: 220),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: isDark ? Colors.white10 : Colors.black12),
                ),
                child: _tags.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No tags loaded',
                            style: TextStyle(fontSize: 14, color: Colors.grey)),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        itemCount: _tags.length,
                        itemBuilder: (context, i) {
                          final t    = _tags[i];
                          final id   = (t['id'] as num).toInt();
                          final name = t['name']?.toString() ?? '';
                          final isSel = _tagIds.contains(id);

                          return InkWell(
                            onTap: () {
                              setState(() {
                                if (isSel) {
                                  _tagIds.remove(id);
                                } else {
                                  _tagIds.add(id);
                                }
                              });
                              setOverlayState(() {});
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: Checkbox(
                                      value: isSel,
                                      activeColor: primaryColor,
                                      onChanged: (v) {
                                        setState(() {
                                          if (isSel) {
                                            _tagIds.remove(id);
                                          } else {
                                            _tagIds.add(id);
                                          }
                                        });
                                        setOverlayState(() {});
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: isSel
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.black87),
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

    overlay.insert(entry);
    _tagOverlay = entry;
  }

  /// ── DateTime Picker ────────────────────────────────────────────────────────

  /// Lets the user pick a date and then a time for the planned start
  /// ([isStart] true) or end. Rejects a start after the end (or the reverse) with
  /// a warning.
  Future<void> _pickDateTime({required bool isStart}) async {
    final now = DateTime.now();
    final initial = isStart
        ? (_plannedStart ?? now)
        : (_plannedEnd ?? _plannedStart ?? now);

    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: primaryColor,
            onPrimary: Colors.white,
            onSurface: Theme.of(context).brightness == Brightness.dark
                ? Colors.white
                : Colors.black87,
          ),
          datePickerTheme: DatePickerThemeData(
            backgroundColor: Theme.of(context).brightness == Brightness.dark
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
    if (date == null) return;

    if (!mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(
            primary: primaryColor,
            onPrimary: Colors.white,
            onSurface: Theme.of(context).brightness == Brightness.dark
                ? Colors.white
                : Colors.black87,
            surface: Theme.of(context).brightness == Brightness.dark
                ? AppColors.cardDark
                : Colors.white,
          ),
          timePickerTheme: TimePickerThemeData(
            backgroundColor: Theme.of(context).brightness == Brightness.dark
                ? AppColors.cardDark
                : Colors.white,
            hourMinuteColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? primaryColor
                    : (Theme.of(context).brightness == Brightness.dark
                        ? AppColors.inputFillDark
                        : AppColors.inputFillLight)),
            hourMinuteTextColor: WidgetStateColor.resolveWith((states) =>
                states.contains(WidgetState.selected)
                    ? Colors.white
                    : (Theme.of(context).brightness == Brightness.dark
                        ? Colors.white
                        : Colors.black87)),
            dialHandColor: primaryColor,
            dialBackgroundColor:
                Theme.of(context).brightness == Brightness.dark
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
    if (time == null) return;
    if (!mounted) return;

    final result = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (isStart) {
      if (_plannedEnd != null && result.isAfter(_plannedEnd!)) {
        CustomSnackbar.showWarning(context, 'Planned start date must be before planned end date.');
        return;
      }
      setState(() => _plannedStart = result);
    } else {
      if (_plannedStart != null && result.isBefore(_plannedStart!)) {
        CustomSnackbar.showWarning(context, 'Planned end date must be after planned start date.');
        return;
      }
      setState(() => _plannedEnd = result);
    }
  }

  /// Rounded, filled decoration shared by input-like containers.
  BoxDecoration _fieldDeco(bool isDark) {
    return BoxDecoration(
      color: isDark ? AppColors.inputFillDark : AppColors.inputFillLight,
      borderRadius: BorderRadius.circular(10),
    );
  }
}
