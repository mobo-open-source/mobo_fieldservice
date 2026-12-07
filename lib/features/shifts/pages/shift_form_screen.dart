import 'package:mobo_feild_service/shared/widgets/pinned_action_bar.dart';
import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/planning_fsm_service.dart' show ProjectOptions;
import '../../../shared/widgets/dialogs/confirm_discard_dialog.dart';
import '../../../shared/widgets/forms/mobo_bool_field.dart';
import '../../../shared/widgets/forms/mobo_form_field.dart';
import '../../../shared/widgets/forms/mobo_search_dropdown_field.dart';
import '../../../shared/widgets/forms/mobo_section_card.dart';
import '../../../shared/widgets/forms/mobo_selector_field.dart';
import '../../../shared/widgets/forms/multi_select_tags_dropdown.dart';
import '../../../shared/widgets/pickers/customer_typeahead_field.dart';
import '../../../shared/widgets/pickers/duration_picker_sheet.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../model/shift_model.dart';
import '../services/shift_service.dart';
import 'task_picker_screen.dart';

/// Create / edit an Odoo 20 shift (`planning.slot`) with the web form's
/// fields. Project and Task only show when `project_forecast` is installed
/// (the slot then has them), and follow Odoo's rules:
///
/// * picking a Task sets its Project;
/// * changing the Project drops a Task of another project;
/// * a picked Task fills an empty Resources field with its assignees.
///
/// Start, End and Project (Field Service) are required -- a shift without
/// dates is "unscheduled" and would vanish from the list. Pops with `true`
/// once saved.
class ShiftFormScreen extends StatefulWidget {
  /// Null creates a new shift.
  final ShiftModel? shift;

  /// Tests only; the screen makes its own otherwise.
  final ShiftService? service;

  const ShiftFormScreen({super.key, this.shift, this.service});

  @override
  State<ShiftFormScreen> createState() => _ShiftFormScreenState();
}

/// State for [ShiftFormScreen]; holds the form values and applies Odoo's linking
/// rules between project, task and resources.
class _ShiftFormScreenState extends State<ShiftFormScreen> {
  /// Backend access (the injected one in tests).
  late final ShiftService _service = widget.service ?? ShiftService();
  /// Controller of the customer phone field.
  final _phoneCtrl = TextEditingController();
  /// Controller of the note field.
  final _noteCtrl = TextEditingController();

  /// Names of the `planning.slot` fields this server has; decides which form
  /// fields are shown.
  Set<String> _available = {};
  /// Resource options as `{'id', 'name'}` maps.
  List<Map<String, dynamic>> _resources = [];
  /// Planning role options.
  List<Map<String, dynamic>> _roles = [];
  /// Project options.
  List<Map<String, dynamic>> _projects = [];
  /// Whether the user is a Planning manager (may publish, set warranty).
  bool _isManager = false;
  /// True until the lookup data has been loaded.
  bool _loading = true;
  /// True while a save is in progress.
  bool _saving = false;
  /// True once the user changed something; leaving then asks to discard.
  bool _dirty = false;

  /// Ids of the selected resources.
  final Set<int> _resourceIds = {};
  /// Selected project (`{'id', 'name'}`), or null.
  Map<String, dynamic>? _project;

  /// The company's Field Service project (null when the server has none). A
  /// new shift starts in it, and the Task picker stays in it while the
  /// Project field is empty -- the app only does Field Service.
  Map<String, dynamic>? _fieldServiceProject;

  /// `{'id', 'name', 'project_id'}`.
  Map<String, dynamic>? _task;
  /// Selected customer (`{'id', 'name', 'phone'}`), or null.
  Map<String, dynamic>? _customer;
  /// Whether the user edited the phone; only then is it sent to the server.
  bool _phoneTouched = false;
  /// Chosen start date and time.
  DateTime? _start;
  /// Chosen end date and time.
  DateTime? _end;
  /// Allocated time in hours.
  double? _allocated;

  /// Only an edited Allocated Time is sent; otherwise Odoo computes it from
  /// the dates and the resource's working hours, as the web form does.
  bool _allocatedTouched = false;
  /// Selected planning role (`{'id', 'name'}`), or null.
  Map<String, dynamic>? _role;
  /// Priority from 0 to 3 stars.
  int _priority = 0;
  /// State of the Under Warranty switch.
  bool _underWarranty = false;

  /// True when editing an existing shift, false when creating one.
  bool get _isEdit => widget.shift != null;

  /// Pre-fills the form from the shift being edited, if any, and starts loading
  /// the lookup data.
  @override
  void initState() {
    super.initState();
    final s = widget.shift;
    if (s != null) {
      _resourceIds.addAll(s.resources.map((r) => r.id));
      _project = s.project?.toMap();
      if (s.task != null) {
        _task = {
          'id': s.task!.id,
          'name': s.task!.name,
          'project_id': s.project == null ? false : [s.project!.id, s.project!.name],
        };
      }
      if (s.partner != null) {
        _customer = {
          'id': s.partner!.id,
          'name': s.partner!.name,
          'phone': s.partnerPhone,
        };
      }
      _phoneCtrl.text = s.partnerPhone;
      _start = s.start;
      _end = s.end;
      _allocated = s.allocatedHours;
      _role = s.role?.toMap();
      _priority = s.priority;
      _underWarranty = s.underWarranty;
      _noteCtrl.text = s.note;
    }
    _loadMeta();
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  /// Loads the server's field list, resources, roles, manager flag and (when the
  /// server has projects) project options in one go.
  ///
  /// A resource of the edited shift that the list cannot show stays selectable,
  /// an edited shift keeps its own project, and a new one starts in the Field
  /// Service project.
  Future<void> _loadMeta() async {
    final results = await Future.wait([
      _service.availableFields(),
      _service.fetchResources(),
      _service.fetchRoles(),
      FsmGateway.isPlanningManager(),
    ]);
    final available = results[0] as Set<String>;
    final ProjectOptions options = available.contains('project_id')
        ? await _service.fetchProjectOptions()
        : (projects: <Map<String, dynamic>>[], preselected: null);
    if (!mounted) return;
    setState(() {
      _available = available;
      _isManager = results[3] as bool;
      _resources = List.of(results[1] as List<Map<String, dynamic>>);
      // A resource of this shift the list can't show (other company,
      // archived) still has to stay selectable.
      for (final r in widget.shift?.resources ?? const <ShiftResource>[]) {
        if (!_resources.any((e) => e['id'] == r.id)) {
          _resources.add({'id': r.id, 'name': r.name});
        }
      }
      _roles = List.of(results[2] as List<Map<String, dynamic>>);
      _projects = List.of(options.projects);
      _fieldServiceProject = _match(_projects, options.preselected);
      _role = _match(_roles, _role);
      // A shift being edited keeps its own project (still selectable even
      // when it isn't the Field Service one); a new one starts in Field
      // Service. Not a change of the user's, so leaving stays silent.
      _project = _isEdit ? _match(_projects, _project) : _fieldServiceProject;
      _loading = false;
    });
  }

  /// The list's own instance for [selected] (the dropdown compares by
  /// identity), added to the list when it isn't there.
  Map<String, dynamic>? _match(
    List<Map<String, dynamic>> list,
    Map<String, dynamic>? selected,
  ) {
    if (selected == null) return null;
    for (final item in list) {
      if (item['id'] == selected['id']) return item;
    }
    final copy = {'id': selected['id'], 'name': selected['name'] ?? ''};
    list.insert(0, copy);
    return copy;
  }

  /// Applies [fn] inside `setState` and marks the form as changed.
  void _change(VoidCallback fn) => setState(() {
    fn();
    _dirty = true;
  });

  // ---------------------------------------------------------- behaviour

  /// Sets the project and drops the selected task if it belongs to another
  /// project.
  void _onProjectChanged(Map<String, dynamic>? project) {
    _change(() {
      _project = project;
      final taskProject = ShiftRef.from(_task?['project_id']);
      if (_task != null && taskProject?.id != project?['id']) _task = null;
    });
  }

  /// Opens the task picker (scoped to the chosen project, or the Field Service
  /// project when none is chosen) and applies the result.
  ///
  /// The picked task sets the project, and when no resources are selected they
  /// are filled with the task's assignees, as Odoo does.
  Future<void> _pickTask() async {
    // With the Project field emptied, tasks still come from Field Service
    // only -- picking one sets its project, which has to be Field Service.
    final scope = _project ?? _fieldServiceProject;
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => TaskPickerScreen(
          projectId: scope?['id'] as int?,
          projectName: scope?['name']?.toString(),
          selectedTaskId: _task?['id'] as int?,
        ),
      ),
    );
    if (result == null || !mounted) return;

    _change(() {
      _task = result;
      final taskProject = ShiftRef.from(result['project_id']);
      if (taskProject != null && _project?['id'] != taskProject.id) {
        _project = _match(_projects, taskProject.toMap());
      }
    });

    // Odoo fills an empty Resources field with the task's assignees.
    if (_resourceIds.isEmpty) {
      final ids = await _service.taskAssigneeResources(result['id'] as int);
      if (!mounted || ids.isEmpty || _resourceIds.isNotEmpty) return;
      setState(() => _resourceIds.addAll(ids));
    }
  }

  /// Lets the user pick the start or end date and time.
  ///
  /// Moving the start keeps the shift's length by moving the end when it would
  /// not be after the new start (one hour for a fresh shift).
  Future<void> _pickDate({required bool isStart}) async {
    final now = DateTime.now();
    final initial =
        (isStart ? _start : _end) ??
        (isStart
            ? DateTime(now.year, now.month, now.day, now.hour + 1)
            : (_start ?? now).add(const Duration(hours: 1)));
    final picked = await _pickDateTime(initial);
    if (picked == null || !mounted) return;
    _change(() {
      if (isStart) {
        final duration = (_start != null && _end != null)
            ? _end!.difference(_start!)
            : const Duration(hours: 1);
        _start = picked;
        // Keep the shift's length when its start moves, like Odoo's date
        // range picker; a fresh shift gets one hour.
        if (_end == null || !_end!.isAfter(picked)) {
          _end = picked.add(
            duration.isNegative || duration == Duration.zero
                ? const Duration(hours: 1)
                : duration,
          );
        }
      } else {
        _end = picked;
      }
    });
  }

  /// Lets the user set the allocated time and marks it as edited so it is sent
  /// instead of being computed by Odoo.
  Future<void> _pickAllocated() async {
    final hours = await DurationPickerSheet.pickHours(
      context,
      initialHours: _allocated ?? 0,
    );
    if (hours == null) return;
    _change(() {
      _allocated = hours;
      _allocatedTouched = true;
    });
  }

  /// Error text when the end is not after the start, otherwise null.
  String? get _dateError {
    if (_start == null || _end == null) return null;
    if (!_end!.isAfter(_start!)) return 'The end must be after the start.';
    return null;
  }

  /// The Project (Field Service) is required whenever the server has the
  /// field (`project_forecast`): the app only does Field Service, so a shift
  /// outside a project -- the web allows one -- is not saved from here.
  bool get _projectRequired => _available.contains('project_id');

  /// True when a project is required but none is selected.
  bool get _projectMissing => _projectRequired && _project == null;

  /// Whether the form is valid and idle enough to be saved.
  bool get _canSave =>
      !_loading &&
      !_saving &&
      _start != null &&
      _end != null &&
      _dateError == null &&
      !_projectMissing;

  /// Publish is offered to Planning managers on a draft (or new) shift.
  bool get _canPublish =>
      _isManager &&
      (!_isEdit || widget.shift!.state == ShiftState.draft);

  /// Creates or updates the shift from the form, optionally publishing it.
  ///
  /// Phone, allocated time and warranty are sent only when edited or visible. A
  /// save error is shown in a snackbar and keeps the form open. If [publish] fails
  /// after a successful save, a warning is shown and the screen still closes with
  /// `true`.
  Future<void> _save({bool publish = false}) async {
    if (!_canSave) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);

    final draft = ShiftDraft(
      resourceIds: _resourceIds.toList(),
      projectId: _project?['id'] as int?,
      taskId: _task?['id'] as int?,
      partnerId: _customer?['id'] as int?,
      phone: _customer != null && _phoneTouched ? _phoneCtrl.text : null,
      start: _start!,
      end: _end!,
      allocatedHours: _allocatedTouched ? _allocated : null,
      roleId: _role?['id'] as int?,
      priority: _priority,
      underWarranty: _showWarranty ? _underWarranty : null,
      note: _noteCtrl.text,
    );

    int id;
    try {
      if (_isEdit) {
        id = widget.shift!.id;
        final error = await _service.updateShift(id, draft);
        if (error != null) throw Exception(error);
      } else {
        id = await _service.createShift(draft);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      CustomSnackbar.showError(
        context,
        e.toString().replaceFirst('Exception: ', '').split('\n').first,
      );
      return;
    }

    if (publish) {
      final error = await _service.publish(id);
      if (!mounted) return;
      if (error != null) {
        CustomSnackbar.showWarning(
          context,
          'Shift saved, but it could not be published: $error',
        );
        Navigator.pop(context, true);
        return;
      }
    }
    if (!mounted) return;
    CustomSnackbar.showSuccess(
      context,
      publish
          ? 'Shift saved and published'
          : (_isEdit ? 'Shift updated' : 'Shift created'),
    );
    Navigator.pop(context, true);
  }

  /// Closes the screen, asking to discard first when there are unsaved changes.
  Future<void> _maybeLeave() async {
    if (!_dirty || _saving) {
      Navigator.pop(context);
      return;
    }
    final discard = await ConfirmDiscardDialog.show(context);
    if (discard == true && mounted) Navigator.pop(context);
  }

  /// The Under Warranty switch is shown only if the server has the field, the user
  /// is a manager and a customer is selected.
  bool get _showWarranty =>
      _available.contains('under_warranty') && _isManager && _customer != null;

  // --------------------------------------------------------------- build

  /// Builds the form (Shift, Schedule, Details and Note sections) with the pinned
  /// save footer; back is intercepted to confirm discarding changes.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? Colors.grey[900]! : const Color(0xFFF3F3F3);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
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
            title: Text(
              _isEdit ? 'Edit Shift' : 'Create Shift',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
          body: SafeArea(
            top: false,
            child: _loading
                ? const Center(
                    child: MoboLoader(color: AppColors.primary),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                      _shiftSection(isDark),
                      const SizedBox(height: 16),
                      _scheduleSection(isDark),
                      const SizedBox(height: 16),
                      _detailsSection(isDark),
                      const SizedBox(height: 16),
                      MoboSectionCard(
                        isDark: isDark,
                        title: 'Note',
                        children: [
                          MoboFormField(
                            label: 'Note',
                            isDark: isDark,
                            controller: _noteCtrl,
                            hintText: 'Internal note...',
                            maxLines: 5,
                            onChanged: (_) => _dirty = true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
          ),
          bottomNavigationBar: _loading ? null : _footer(bg, isDark),
        ),
      ),
    );
  }

  /// Builds the Shift section: resources, project, task, customer and phone, each
  /// shown only when the server has the field.
  Widget _shiftSection(bool isDark) {
    final selectedResources = _resources
        .where((r) => _resourceIds.contains(r['id']))
        .toList();
    return MoboSectionCard(
      isDark: isDark,
      title: 'Shift',
      children: [
        MultiSelectTagsDropdown(
          label: 'Resources',
          isDark: isDark,
          title: 'Select Resources',
          hintText: 'Open Shift',
          items: _resources,
          initialValue: selectedResources,
          onSelectionChanged: (items) => _change(() {
            _resourceIds
              ..clear()
              ..addAll(items.map((i) => (i['id'] as num).toInt()));
          }),
        ),
        if (_available.contains('project_id')) ...[
          const SizedBox(height: 16),
          MoboSearchDropdownField<Map<String, dynamic>>(
            label: 'Project',
            isRequired: true,
            isDark: isDark,
            items: _projects,
            selectedItem: _project,
            displayText: (p) => p['name']?.toString() ?? '',
            onChanged: _onProjectChanged,
            hintText: 'Search project...',
          ),
          // Why Save is off: shown once the field was emptied, or right away
          // on an older shift saved without one.
          if (_projectMissing && (_dirty || _isEdit))
            const Padding(
              padding: EdgeInsets.only(top: 4, left: 4),
              child: Text(
                'Select a project.',
                style: TextStyle(color: Colors.red, fontSize: 12),
              ),
            ),
        ],
        if (_available.contains('task_id')) ...[
          const SizedBox(height: 16),
          MoboSelectorField(
            label: 'Task',
            isDark: isDark,
            prefixIcon: HugeIcons.strokeRoundedTask01,
            hintText: _project == null && _fieldServiceProject == null
                ? 'Select a task (any project)'
                : 'Select a task',
            chips: _task == null ? null : [_task!['name']?.toString() ?? ''],
            onChipRemove: (_) => _change(() => _task = null),
            onTap: _pickTask,
          ),
        ],
        if (_available.contains('partner_id')) ...[
          const SizedBox(height: 16),
          _labeled(
            isDark,
            'Customer',
            CustomerTypeaheadField(
              selectedCustomer: _customer,
              isDark: isDark,
              onChanged: (customer) => _change(() {
                _customer = customer;
                _phoneTouched = false;
                final phone = customer?['phone'];
                _phoneCtrl.text = phone is String ? phone : '';
              }),
            ),
          ),
        ],
        if (_customer != null && _available.contains('partner_phone')) ...[
          const SizedBox(height: 16),
          MoboFormField(
            label: 'Phone',
            isDark: isDark,
            controller: _phoneCtrl,
            hintText: 'Phone number',
            keyboardType: TextInputType.phone,
            onChanged: (_) {
              _phoneTouched = true;
              _dirty = true;
            },
          ),
        ],
      ],
    );
  }

  /// Builds the Schedule section: start, end (with the date-order error) and
  /// allocated time.
  Widget _scheduleSection(bool isDark) {
    final error = _dateError;
    return MoboSectionCard(
      isDark: isDark,
      title: 'Schedule',
      children: [
        MoboSelectorField(
          label: 'Start',
          isRequired: true,
          isDark: isDark,
          prefixIcon: HugeIcons.strokeRoundedCalendar03,
          displayValue: _start == null ? null : _format(_start!),
          hintText: 'Select date & time',
          onTap: () => _pickDate(isStart: true),
        ),
        const SizedBox(height: 16),
        MoboSelectorField(
          label: 'End',
          isRequired: true,
          isDark: isDark,
          prefixIcon: HugeIcons.strokeRoundedCalendar03,
          displayValue: _end == null ? null : _format(_end!),
          hintText: 'Select date & time',
          onTap: () => _pickDate(isStart: false),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 4),
            child: Text(
              error,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ),
        const SizedBox(height: 16),
        MoboSelectorField(
          label: 'Allocated Time',
          isDark: isDark,
          prefixIcon: HugeIcons.strokeRoundedClock01,
          displayValue: _allocatedTouched || _isEdit
              ? ShiftModel.formatHours(_allocated ?? 0)
              : null,
          hintText: 'Calculated from the dates',
          onTap: _pickAllocated,
        ),
      ],
    );
  }

  /// Builds the Details section: role, priority and, when allowed, Under Warranty.
  Widget _detailsSection(bool isDark) {
    return MoboSectionCard(
      isDark: isDark,
      title: 'Details',
      children: [
        if (_available.contains('role_id'))
          MoboSearchDropdownField<Map<String, dynamic>>(
            label: 'Role',
            isDark: isDark,
            items: _roles,
            selectedItem: _role,
            displayText: (r) => r['name']?.toString() ?? '',
            onChanged: (r) => _change(() => _role = r),
            hintText: 'e.g. Bartender',
          ),
        if (_available.contains('priority')) ...[
          const SizedBox(height: 16),
          _labeled(isDark, 'Priority', _stars(isDark)),
        ],
        if (_showWarranty) ...[
          const SizedBox(height: 16),
          MoboBoolField(
            label: 'Under Warranty',
            value: _underWarranty,
            isDark: isDark,
            onChanged: (v) => _change(() => _underWarranty = v),
          ),
        ],
      ],
    );
  }

  /// Builds the three-star priority selector; tapping the current level clears it.
  Widget _stars(bool isDark) => Row(
    children: [
      for (var i = 0; i < 3; i++)
        GestureDetector(
          onTap: () =>
              _change(() => _priority = (i + 1 == _priority) ? 0 : i + 1),
          child: Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Icon(
              i < _priority ? Icons.star_rounded : Icons.star_outline_rounded,
              size: 28,
              color: i < _priority
                  ? const Color(0xFFFFB800)
                  : (isDark ? Colors.white30 : Colors.black26),
            ),
          ),
        ),
    ],
  );

  /// Builds the pinned action bar: Save (plus Save & Publish for managers on a
  /// draft or new shift), disabled until the form is valid.
  Widget _footer(Color bg, bool isDark) {
    final saveStyle = ElevatedButton.styleFrom(
      elevation: 0,
      backgroundColor: AppColors.primary,
      foregroundColor: Colors.white,
      // Mobo while saving too: grey only means "form not complete".
      disabledBackgroundColor: _saving
          ? AppColors.primary
          : (isDark ? Colors.grey[700]! : const Color(0xFFBDBDBD)),
      disabledForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    final spinner = const ButtonLoading(label: 'Saving...');
    const label = TextStyle(fontSize: 16, fontWeight: FontWeight.bold);

    return PinnedActionBar(
      child: Row(
        children: [
          if (_canPublish) ...[
            Expanded(
              child: SizedBox(
                height: 48,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    side: const BorderSide(color: AppColors.primary, width: 1.5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: _canSave ? () => _save() : null,
                  child: const Text('Save', style: label),
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: SizedBox(
              height: 48,
              child: ElevatedButton(
                style: saveStyle,
                onPressed: _canSave
                    ? () => _save(publish: _canPublish)
                    : null,
                child: _saving
                    ? spinner
                    : Text(
                        _canPublish ? 'Save & Publish' : 'Save',
                        style: label,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Wraps [child] under a small [label] text.
  Widget _labeled(bool isDark, String label, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: isDark ? Colors.white70 : const Color(0xFF7F7F7F),
        ),
      ),
      const SizedBox(height: 8),
      child,
    ],
  );

  /// Formats [d] as `Mon d, yyyy  h:mm AM/PM` for the date selectors.
  String _format(DateTime d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}, ${d.year}  '
        '$hour:${two(d.minute)} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Date then time, in the app's picker theme.
  Future<DateTime?> _pickDateTime(DateTime initial) async {
    ThemeData themed(BuildContext ctx) {
      final dark = Theme.of(ctx).brightness == Brightness.dark;
      return Theme.of(ctx).copyWith(
        colorScheme: Theme.of(ctx).colorScheme.copyWith(
          primary: AppColors.primary,
          onPrimary: Colors.white,
          onSurface: dark ? Colors.white : Colors.black87,
          surface: dark ? AppColors.cardDark : Colors.white,
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: AppColors.primary),
        ),
      );
    }

    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
      builder: (ctx, child) => Theme(data: themed(ctx), child: child!),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (ctx, child) => Theme(data: themed(ctx), child: child!),
    );
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }
}
