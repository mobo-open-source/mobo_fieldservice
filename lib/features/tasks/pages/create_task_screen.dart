import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart';
import 'dart:async';

import 'package:flutter/material.dart';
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

class CreateTaskScreen extends StatefulWidget {
  const CreateTaskScreen({super.key});
  @override
  State<CreateTaskScreen> createState() => _CreateTaskScreenState();
}

class _CreateTaskScreenState extends State<CreateTaskScreen> {
  final _service    = TaskService();
  final _formKey    = GlobalKey<FormState>();
  final _scrollCtrl = ScrollController();

  /// Plain text fields
  final _titleCtrl = TextEditingController();
  final _hoursCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _descriptionCtrl = TextEditingController();

  /// Meta lists loaded once
  List<Map<String, dynamic>> _projects   = [];
  List<Map<String, dynamic>> _stages     = [];
  List<Map<String, dynamic>> _worksheets = [];
  List<Map<String, dynamic>> _users      = [];
  List<Map<String, dynamic>> _tags       = [];

  /// Selections
  Map<String, dynamic>? _selectedProject;
  Map<String, dynamic>? _selectedStage;
  Map<String, dynamic>? _selectedWorksheet;
  final Set<int> _assigneeIds = {};
  final Set<int> _tagIds      = {};
  Map<String, dynamic>? _selectedCustomer;
  int       _priority     = 0;
  /// Odoo 17/18 only support priority 0-1 (Low/High) vs 0-3 (+Medium/Urgent)
  /// on 19+ — bounds how many stars are selectable so the value saved is
  /// always valid for the connected server. Defaults to 3 until probed.
  int       _maxPriority  = 3;
  DateTime? _plannedStart;
  DateTime? _plannedEnd;
  bool      _underWarranty = false;

  /// FSM feature flags — false until confirmed by Odoo settings fetch
  bool _showWorksheetSection = false;
  bool _showWarrantySection  = false;

  bool _loadingMeta = true;
  bool _saving      = false;

  bool get _canSubmit =>
      _titleCtrl.text.trim().isNotEmpty &&
      _selectedProject != null &&
      _selectedCustomer != null &&
      _assigneeIds.isNotEmpty;

  bool get _hasChanges =>
      _titleCtrl.text.trim().isNotEmpty ||
      _selectedProject != null ||
      _selectedCustomer != null ||
      _assigneeIds.isNotEmpty ||
      _tagIds.isNotEmpty ||
      _phoneCtrl.text.trim().isNotEmpty ||
      _descriptionCtrl.text.trim().isNotEmpty ||
      _hoursCtrl.text.trim().isNotEmpty ||
      _plannedStart != null ||
      _plannedEnd != null ||
      _priority > 0;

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

  void _rebuild() => setState(() {});

  void _removeAllOverlays() {
    _projectOverlay?.remove();   _projectOverlay  = null;
    _stageOverlay?.remove();     _stageOverlay    = null;
    _worksheetOverlay?.remove(); _worksheetOverlay = null;
    _assigneeOverlay?.remove();  _assigneeOverlay  = null;
    _tagOverlay?.remove();       _tagOverlay       = null;
  }

  void _removeOverlay(OverlayEntry? entry, void Function(dynamic) setter) {
    entry?.remove();
    setter(null);
  }

  /// ── Load meta ──────────────────────────────────────────────────────────────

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
    setState(() {
      _projects               = results[0] as List<Map<String, dynamic>>;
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
  }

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

  /// ── Filter helpers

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

  /// ── Date picker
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

  static String _preciseHoursText(double hours) {
    var text = hours.toStringAsFixed(4);
    while (text.endsWith('0')) {
      text = text.substring(0, text.length - 1);
    }
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    return text;
  }

  /// ── Submit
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
    final id = await _service.createTask(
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
    if (!mounted) return;
    setState(() => _saving = false);
    if (id != null) {
      CustomSnackbar.showSuccess(context, 'Task created successfully');
      Navigator.pop(context, true);
    } else {
      /// On Odoo 20 the server says why (e.g. no right to create visits).
      final reason = FsmGateway.isPlanningCached
          ? PlanningFsmService.lastCreateError
          : null;
      CustomSnackbar.showError(
        context,
        reason == null || reason.isEmpty
            ? 'Failed to create task. Please try again.'
            : reason.split('\n').first,
      );
    }
  }

  /// ── Build

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg     = isDark ? AppColors.scaffoldDark : const Color(0xFFF2F3F7);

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
                child: CircularProgressIndicator(
                    color: primaryColor, strokeWidth: 2.5))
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
                    child: _createButton(isDark),
                  ),
                ],
              )),
      ),
      ),
    );
  }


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



  Widget _createButton(bool isDark) {
    final enabled = _canSubmit && !_saving;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: double.infinity,
      height: 52,
      decoration: BoxDecoration(
        color: enabled ? primaryColor : AppColors.buttonDisabledBg(isDark),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: enabled ? _submit : null,
          child: Center(
            child: _saving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2.2))
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add_task_rounded,
                          size: 20,
                          color: enabled
                              ? Colors.white
                              : AppColors.buttonDisabledFg),
                      const SizedBox(width: 8),
                      Text('Create Task',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: enabled
                                  ? Colors.white
                                  : AppColors.buttonDisabledFg)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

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

  BoxDecoration _fieldDeco(bool isDark) => BoxDecoration(
        color: AppColors.inputFill(isDark),
        borderRadius: BorderRadius.circular(10),
      );

  Color _stageColor(String name) => TaskStatusColors.forStage(name);

  String _formatDateTime(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/'
        '${dt.month.toString().padLeft(2, '0')}/'
        '${dt.year}  '
        '${dt.hour.toString().padLeft(2, '0')}:'
        '${dt.minute.toString().padLeft(2, '0')}';
  }
}

class _TagCheckboxPanel extends StatefulWidget {
  final bool isDark;
  final List<Map<String, dynamic>> allTags;
  final Set<int> initialSelected;
  final ValueChanged<Set<int>> onAdd;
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

class _TagCheckboxPanelState extends State<_TagCheckboxPanel> {
  late Set<int> _pending;
  late List<Map<String, dynamic>> _filtered;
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

  void _filter(String q) => setState(() {
        _filtered = q.trim().isEmpty
            ? List.from(widget.allTags)
            : widget.allTags
                .where((t) => (t['name']?.toString() ?? '')
                    .toLowerCase()
                    .contains(q.toLowerCase()))
                .toList();
      });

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

          /// Fixed-height scrollable list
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

          /// Cancel / Add buttons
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

class _AssigneeCheckboxPanel extends StatefulWidget {
  final bool isDark;
  final List<Map<String, dynamic>> allUsers;
  final Set<int> initialSelected;
  final ValueChanged<Set<int>> onAdd;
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

class _AssigneeCheckboxPanelState extends State<_AssigneeCheckboxPanel> {
  late Set<int> _pending;
  late List<Map<String, dynamic>> _filtered;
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

  void _filter(String q) => setState(() {
        _filtered = q.trim().isEmpty
            ? List.from(widget.allUsers)
            : widget.allUsers
                .where((u) => (u['name']?.toString() ?? '')
                    .toLowerCase()
                    .contains(q.toLowerCase()))
                .toList();
      });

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

          /// Fixed-height scrollable list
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

          /// Cancel / Add buttons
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
