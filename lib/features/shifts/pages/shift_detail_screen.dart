import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../shared/helper/contact_launcher.dart';
import '../../../shared/widgets/dialogs/common_dialog.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../../shared/widgets/loaders/loading_widget.dart';
import '../../../shared/widgets/signature/signature_capture_sheet.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import '../../dashboard/provider/dashboard_task_provider.dart';
import '../../dashboard/provider/task_stats_provider.dart';
import '../../map/provider/map_provider.dart';
import '../../tasks/model/task_model.dart';
import '../../tasks/pages/report_viewer_screen.dart';
import '../../tasks/pages/task_sale_orders_screen.dart';
import '../../tasks/pages/worksheet_screen.dart';
import '../../tasks/services/sale_order_service.dart';
import '../../tasks/services/task_product_service.dart';
import '../../tasks/services/task_service.dart';
import '../../tasks/widgets/detail/info_content.dart';
import '../../tasks/widgets/detail/products_content.dart';
import '../../tasks/widgets/detail/task_hours_bottom_sheet.dart';
import '../../tasks/widgets/detail/task_info_card.dart';
import '../../tasks/widgets/detail/task_pill_tab.dart';
import '../../tasks/widgets/detail/timesheet_content.dart';
import '../model/shift_model.dart';
import '../provider/shift_list_provider.dart';
import '../services/shift_service.dart';
import '../widgets/shift_widgets.dart';
import '../../../core/services/odoo_session_manager.dart';
import 'shift_form_screen.dart';

/// Odoo 20 shift (`planning.slot`) detail, laid out like the web form:
/// status bar and Publish, then Resources, Project, Task, Customer, Phone,
/// Date, Allocated Time, Role, Priority, Sales Order, Under Warranty,
/// Company and the Note. The visit workflow (Start / timer / Finish), the
/// timesheets, products and worksheet are the same ones the task screens
/// already use on Odoo 20.
///
/// Pops with `true` when anything changed, so the list it came from reloads.
class ShiftDetailScreen extends StatefulWidget {
  /// Id of the `planning.slot` to show; the task services use the same id.
  final int shiftId;

  /// Already loaded by the caller (shown until the fresh read arrives).
  final TaskModel? initialTask;

  /// From the running-timer notification: 'stop' or 'finish'.
  final String? autoTimerAction;

  const ShiftDetailScreen({
    super.key,
    required this.shiftId,
    this.initialTask,
    this.autoTimerAction,
  });

  @override
  State<ShiftDetailScreen> createState() => _ShiftDetailScreenState();
}

/// Entries of the app bar overflow menu.
enum _Action {
  resetToDraft,
  complete,
  signReport,
  viewReport,
  saleOrders,
  location,
  delete,
}

/// State for [ShiftDetailScreen]; loads the shift and its task view and runs the
/// publish, complete, sign, report and delete actions.
class _ShiftDetailScreenState extends State<ShiftDetailScreen> {
  /// Backend access for shift reads and writes.
  final _shiftService = ShiftService();
  /// Task backend reused for the timer, timesheets, report and signature.
  final _taskService = TaskService();
  /// Controls the swipeable Note / Timesheet / Products / Other Info pages.
  final _pageController = PageController();

  /// The loaded shift; null until the first successful read.
  ShiftModel? _shift;
  /// The same record as a [TaskModel], feeding the shared task widgets (timer,
  /// timesheets, products, worksheet).
  TaskModel? _task;
  /// True during a non-silent load.
  bool _loading = true;
  /// Message shown when the shift could not be loaded, or null.
  String? _loadError;
  /// Whether the user is a Planning manager (may publish and reset to draft).
  bool _isManager = false;
  /// Whether the warranty option is enabled in the Field Service settings.
  bool _showWarrantySection = false;
  /// Set once something changed, so the screen pops with `true` and the caller
  /// reloads.
  bool _changed = false;
  /// Number of sales orders linked to this shift.
  int _saleOrderCount = 0;
  /// Index of the selected tab.
  int _tabIndex = 0;
  /// Incremented after every load; used in the tab contents' keys so they rebuild
  /// with fresh data.
  int _refreshKey = 0;
  /// Timer action from the notification still to be applied by the workflow card.
  String? _pendingTimerAction;
  /// Message of the blocking loading overlay, or null when hidden.
  String? _overlay;

  /// Seeds the task from the caller, loads the shift and checks, in the
  /// background, the Planning manager role and the warranty setting.
  @override
  void initState() {
    super.initState();
    _task = widget.initialTask;
    _pendingTimerAction = widget.autoTimerAction;
    _load();
    FsmGateway.isPlanningManager().then((v) {
      if (mounted && v != _isManager) setState(() => _isManager = v);
    });
    _taskService.fetchFsmSettings().then((s) {
      if (mounted && s.warrantyEnabled != _showWarrantySection) {
        setState(() => _showWarrantySection = s.warrantyEnabled);
      }
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// [silent] keeps the page on screen while reloading.
  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final results = await Future.wait([
        _shiftService.fetchShift(widget.shiftId),
        _taskService.fetchTaskById(
          widget.shiftId,
          includeWarranty: _showWarrantySection,
        ),
      ]);
      if (!mounted) return;
      final shift = results[0] as ShiftModel?;
      setState(() {
        _shift = shift ?? _shift;
        _task = (results[1] as TaskModel?) ?? _task;
        _loading = false;
        _loadError = shift == null && _shift == null
            ? 'This shift no longer exists.'
            : null;
        _refreshKey++;
      });
      _loadSaleOrderCount();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_shift == null) {
          _loadError = e.toString().replaceFirst('Exception: ', '');
        }
      });
      if (_shift != null) {
        CustomSnackbar.showError(context, 'Could not refresh this shift.');
      }
    }
  }

  /// Refreshes [_saleOrderCount]; failures are ignored.
  Future<void> _loadSaleOrderCount() async {
    try {
      final count = await SaleOrderService().countLinkedOrders(widget.shiftId);
      if (mounted && count != _saleOrderCount) {
        setState(() => _saleOrderCount = count);
      }
    } catch (_) {}
  }

  /// Something changed: reload this page and every list showing shifts.
  Future<void> _afterChange() async {
    _changed = true;
    context.read<ShiftListProvider>().refresh();
    context.read<TaskStatsProvider>().refresh();
    context.read<DashboardTaskProvider>().refresh();
    await _load(silent: true);
  }

  /// Runs [action] behind a blocking overlay showing [message].
  ///
  /// [action] returns an error message or null. An error is shown in a snackbar;
  /// otherwise the optional [success] message is shown and the page and lists are
  /// reloaded.
  Future<void> _run(String message, Future<String?> Function() action,
      {String? success}) async {
    setState(() => _overlay = message);
    String? error;
    try {
      error = await action();
    } catch (e) {
      error = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() => _overlay = null);
    if (error != null) {
      CustomSnackbar.showError(context, error);
      return;
    }
    if (success != null) CustomSnackbar.showSuccess(context, success);
    await _afterChange();
  }

  // ------------------------------------------------------------- actions

  /// Publishes the shift (Draft to Scheduled) and notifies its people.
  Future<void> _publish() => _run(
    'Publishing shift...',
    () => _shiftService.publish(widget.shiftId),
    success: 'Shift published',
  );

  /// After confirmation, sends the shift back to Draft.
  Future<void> _resetToDraft() async {
    final ok = await _confirm(
      title: 'Reset to Draft',
      message:
          'The shift goes back to draft and is hidden from the people it is '
          'assigned to until it is published again.',
      confirm: 'Reset',
      icon: HugeIcons.strokeRoundedArrowTurnBackward,
    );
    if (ok) {
      await _run(
        'Resetting to draft...',
        () => _shiftService.resetToDraft(widget.shiftId),
        success: 'Shift reset to draft',
      );
    }
  }

  /// After confirmation, marks the shift completed.
  ///
  /// The prompt warns that Odoo also adds a timesheet for the planned time when
  /// the task has a timer. Any travel-fee note left by the product service is then
  /// shown.
  Future<void> _complete() async {
    var message = 'Are you sure you want to mark this shift as completed?';
    final task = _task;
    if (task != null && task.displayTimesheetTimer && task.allocatedHours > 0) {
      message +=
          '\n\nOdoo will also add a timesheet for the planned time '
          '(${ShiftModel.formatHours(task.allocatedHours)}) when the shift is '
          'completed, in addition to the time you recorded.';
    }
    final ok = await _confirm(
      title: 'Complete',
      message: message,
      confirm: 'Confirm',
      icon: HugeIcons.strokeRoundedCheckmarkCircle02,
    );
    if (!ok) return;
    await _run(
      'Completing shift...',
      () => _taskService.markTaskAsDone(widget.shiftId),
      success: 'Shift completed',
    );
    final note = TaskProductService.lastTravelFeeNote;
    if (note != null && mounted) {
      TaskProductService.lastTravelFeeNote = null;
      CustomSnackbar.showInfo(context, note);
    }
  }

  /// Captures the customer's signature and saves it on the visit; if the report is
  /// already signed it only says by whom.
  Future<void> _signReport() async {
    final task = _task;
    if (task != null && task.isSigned) {
      CustomSnackbar.showInfo(
        context,
        'This report was already signed by ${task.signedBy}.',
      );
      return;
    }
    final result = await SignatureCaptureSheet.show(context);
    if (result == null || !mounted) return;
    await _run(
      'Saving signature...',
      () => _taskService.signVisit(
        widget.shiftId,
        base64Png: result.base64Png,
        signedBy: result.signedBy,
      ),
      success: 'Signature saved',
    );
  }

  /// Downloads the worksheet report and opens it in the report viewer.
  Future<void> _viewReport() async {
    setState(() => _overlay = 'Loading report...');
    try {
      final file = await _taskService.downloadTaskReport(widget.shiftId);
      if (!mounted) return;
      setState(() => _overlay = null);
      if (file == null) throw Exception('Could not download the report.');
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ReportViewerScreen(file: file, title: _shift?.title ?? 'Report'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _overlay = null);
      CustomSnackbar.showError(
        context,
        'Failed to load report: ${e.toString().replaceFirst('Exception: ', '')}',
      );
    }
  }

  /// Opens the list of sales orders linked to this shift.
  void _openSaleOrders() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TaskSaleOrdersScreen(
          taskId: widget.shiftId,
          taskName: _shift?.title ?? '',
        ),
      ),
    );
  }

  /// Switches the home screen to the map tab, asks it to jump to this shift and
  /// leaves this screen.
  void _showOnMap() {
    final map = context.read<MapProvider>();
    map.setActiveHomeTab(3);
    map.setPendingJumpTaskId(widget.shiftId);
    Navigator.pop(context, _changed ? true : null);
  }

  /// After a destructive confirmation, deletes the shift, refreshes the shift,
  /// stats and dashboard providers and closes the screen with `true`.
  Future<void> _delete() async {
    final ok = await _confirm(
      title: 'Delete Shift',
      message:
          'This action is permanent and cannot be undone. Are you sure you '
          'want to delete this shift?',
      confirm: 'Delete',
      icon: HugeIcons.strokeRoundedDelete02,
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _overlay = 'Deleting shift...');
    final error = await _taskService.deleteTask(widget.shiftId);
    if (!mounted) return;
    setState(() => _overlay = null);
    if (error != null) {
      CustomSnackbar.showError(context, error);
      return;
    }
    context.read<ShiftListProvider>().refresh();
    context.read<TaskStatsProvider>().refresh();
    context.read<DashboardTaskProvider>().refresh();
    CustomSnackbar.showSuccess(context, 'Shift deleted');
    Navigator.pop(context, true);
  }

  /// Opens the shift form and reloads this page and the lists if it saved.
  Future<void> _edit() async {
    final shift = _shift;
    if (shift == null) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => ShiftFormScreen(shift: shift)),
    );
    if (saved == true && mounted) await _afterChange();
  }

  /// Shows a confirmation dialog; returns true only when the user confirms.
  Future<bool> _confirm({
    required String title,
    required String message,
    required String confirm,
    required List<List<dynamic>> icon,
    bool destructive = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: title,
        message: message,
        icon: icon,
        topIconCentered: true,
        destructivePrimary: destructive,
        secondaryLabel: 'Cancel',
        onSecondary: () => Navigator.of(ctx).pop(false),
        primaryLabel: confirm,
        onPrimary: () => Navigator.of(ctx).pop(true),
      ),
    );
    return ok == true;
  }

  /// Animates the tab pages to [index], or just selects it when the page view is
  /// not attached yet.
  void _goToTab(int index) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeInOutCubic,
      );
    } else {
      setState(() => _tabIndex = index);
    }
  }

  // --------------------------------------------------------------- build

  /// Builds the screen: app bar with worksheet, edit and overflow actions, the body,
  /// and the hours bar. Back pops with `true` only when something changed.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final shift = _shift;
    final task = _task;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed ? true : null);
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: AppBar(
              elevation: 0,
              scrolledUnderElevation: 0,
              surfaceTintColor: Colors.transparent,
              leading: IconButton(
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedArrowLeft01,
                  color: isDark ? Colors.white : Colors.black,
                ),
                onPressed: () => Navigator.pop(context, _changed ? true : null),
              ),
              title: Text(
                'Shift Details',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              actions: [
                if (shift != null &&
                    task != null &&
                    task.allowWorksheets &&
                    task.worksheetTemplateId != null)
                  IconButton(
                    tooltip: 'Worksheet',
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedTask02,
                      color: isDark ? Colors.white54 : Colors.black54,
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => WorksheetScreen(
                          taskId: shift.id,
                          taskName: shift.title,
                        ),
                      ),
                    ),
                  ),
                if (shift != null)
                  IconButton(
                    tooltip: 'Edit',
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedPencilEdit02,
                      color: isDark ? Colors.white54 : Colors.black54,
                    ),
                    onPressed: _edit,
                  ),
                if (shift != null) _menu(shift, isDark),
                const SizedBox(width: 4),
              ],
              systemOverlayStyle: isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
            ),
            bottomNavigationBar: task == null || shift == null
                ? null
                : TaskHoursBottomSheet(task: task, isDark: isDark),
            body: SafeArea(top: false, child: _body(isDark)),
          ),
          if (_overlay != null) LoadingWidget(message: _overlay, overlay: true),
        ],
      ),
    );
  }

  /// Builds the loader or error view while there is no shift, otherwise the
  /// pull-to-refresh content: header card, workflow card, details card and the
  /// tabbed pages.
  Widget _body(bool isDark) {
    final shift = _shift;
    if (shift == null) {
      if (_loading) {
        return const Center(
          child: MoboLoader(color: AppColors.primary),
        );
      }
      return CommonErrorWidget(
        title: 'Failed to Load Shift',
        message: _loadError ?? 'Something went wrong.',
        onRetry: () {
              OdooSessionManager.recheckServer();
              _load();
            },
      );
    }

    final tabs = _tabs(shift, isDark);
    if (_tabIndex >= tabs.length) _tabIndex = tabs.length - 1;

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () {
              // A module may have been installed meanwhile (see
              // OdooSessionManager.recheckServer).
              OdooSessionManager.recheckServer();
              return _load(silent: true);
            },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _headerCard(shift, isDark, tabs),
            if (_showWorkflow(shift)) ...[
              const SizedBox(height: 12),
              _card(
                isDark,
                TaskInfoCard(
                  task: _task!,
                  isDark: isDark,
                  stageColor: shift.state.color,
                  actionsOnly: true,
                  onTimerSaved: _afterChange,
                  onVisitStarted: _afterChange,
                  onCompleteVisit: _complete,
                  autoAction: _pendingTimerAction,
                  onAutoActionHandled: () => _pendingTimerAction = null,
                ),
              ),
            ],
            const SizedBox(height: 12),
            _detailsCard(shift, isDark),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < tabs.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    TaskPillTab(
                      label: tabs[i].$1,
                      selected: _tabIndex == i,
                      isDark: isDark,
                      onTap: () => _goToTab(i),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              height: MediaQuery.of(context).size.height * 0.45,
              clipBehavior: Clip.antiAlias,
              decoration: _cardDecoration(isDark),
              child: PageView.builder(
                controller: _pageController,
                onPageChanged: (i) => setState(() => _tabIndex = i),
                itemCount: tabs.length,
                itemBuilder: (_, i) => RepaintBoundary(
                  child: SingleChildScrollView(child: tabs[i].$2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The visit workflow card: hidden once completed, and for a draft a
  /// manager can publish (the Publish button above is the next step).
  bool _showWorkflow(ShiftModel shift) =>
      _task != null &&
      shift.state != ShiftState.completed &&
      !(shift.state == ShiftState.draft && _isManager);

  /// Returns the tab labels with their content: Note always, and Timesheet,
  /// Products (only when materials are allowed) and Other Info once the task is
  /// loaded.
  List<(String, Widget)> _tabs(ShiftModel shift, bool isDark) {
    final task = _task;
    return [
      ('Note', _NoteContent(note: shift.note, isDark: isDark)),
      if (task != null)
        (
          'Timesheet',
          TimesheetContent(
            key: ValueKey('ts$_refreshKey'),
            task: task,
            isDark: isDark,
            onChanged: () => _load(silent: true),
          ),
        ),
      if (task != null && task.allowMaterial)
        (
          'Products',
          ProductsContent(
            key: ValueKey('prod$_refreshKey'),
            task: task,
            isDark: isDark,
          ),
        ),
      if (task != null)
        (
          'Other Info',
          InfoContent(
            key: ValueKey('info$_refreshKey'),
            task: task,
            isDark: isDark,
            showWarrantySection: _showWarrantySection,
          ),
        ),
    ];
  }

  /// Decoration of the screen's cards (rounded, hairline border, soft shadow in
  /// light mode only).
  BoxDecoration _cardDecoration(bool isDark) => BoxDecoration(
    color: isDark ? AppColors.cardDark : Colors.white,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(
      color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
      width: 0.5,
    ),
    boxShadow: [
      if (!isDark)
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.05),
          offset: const Offset(0, 6),
          blurRadius: 16,
          spreadRadius: 2,
        ),
    ],
  );

  /// Wraps [child] in a padded, full-width card.
  Widget _card(bool isDark, Widget child) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: _cardDecoration(isDark),
    child: child,
  );

  /// Builds the top card: status bar, title, the Publish button (for managers when
  /// the shift can be published) and the Recorded chip that jumps to the Timesheet
  /// tab in [tabs].
  Widget _headerCard(
    ShiftModel shift,
    bool isDark,
    List<(String, Widget)> tabs,
  ) {
    final timesheetTab = tabs.indexWhere((t) => t.$1 == 'Timesheet');
    final canPublish = _isManager && shift.canPublish;
    return _card(
      isDark,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ShiftStatusBar(state: shift.state, isDark: isDark),
          const SizedBox(height: 12),
          Text(
            shift.title,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.primary,
            ),
          ),
          if (canPublish || shift.allowTimesheets) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                if (canPublish)
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          elevation: 0,
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: _publish,
                        icon: const HugeIcon(
                          icon: HugeIcons.strokeRoundedSent,
                          color: Colors.white,
                          size: 18,
                        ),
                        label: const Text(
                          'Publish',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (canPublish && shift.allowTimesheets)
                  const SizedBox(width: 10),
                if (shift.allowTimesheets)
                  _RecordedChip(
                    hours: shift.recordedHours,
                    isDark: isDark,
                    onTap: timesheetTab < 0 ? null : () => _goToTab(timesheetTab),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Builds the card of label/value rows mirroring Odoo's form: resources,
  /// project, task, customer with address and Navigate link, phone, dates,
  /// allocated time, role, priority, sales order, warranty and company. Optional
  /// rows appear only when the server has the field.
  Widget _detailsCard(ShiftModel shift, bool isDark) {
    final value = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      color: isDark ? Colors.white : Colors.black87,
    );
    final muted = TextStyle(
      fontSize: 14,
      fontStyle: FontStyle.italic,
      color: isDark ? Colors.white38 : Colors.black38,
    );
    Widget text(String? v, {String empty = 'None'}) =>
        v == null || v.isEmpty ? Text(empty, style: muted) : Text(v, style: value);

    final allocated = ShiftModel.formatHours(shift.allocatedHours);
    final phone = ContactLauncher.cleanPhone(shift.partnerPhone);

    return _card(
      isDark,
      Column(
        children: [
          _row('Resources', ShiftResourceChips(resources: shift.resources, isDark: isDark), isDark),
          if (shift.hasProject) _row('Project', text(shift.project?.name), isDark),
          if (shift.hasTask) _row('Task', text(shift.task?.name), isDark),
          _row(
            'Customer',
            shift.partner == null
                ? text(null)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(shift.partner!.name, style: value),
                      if (shift.partnerAddress.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          shift.partnerAddress,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 4),
                        InkWell(
                          onTap: () => ContactLauncher.navigate(
                            context,
                            shift.partnerAddress.replaceAll('\n', ', '),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              'Navigate',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
            isDark,
          ),
          if (shift.hasPhone && shift.partner != null)
            _row(
              'Phone',
              phone.isEmpty
                  ? text(null)
                  : InkWell(
                      onTap: () => ContactLauncher.dial(context, shift.partnerPhone),
                      child: Text(
                        shift.partnerPhone,
                        style: value.copyWith(color: AppColors.primary),
                      ),
                    ),
              isDark,
            ),
          _row('Date', text(shift.dateRange, empty: 'Not scheduled'), isDark),
          _row(
            'Allocated Time',
            Text(
              shift.hasBreak
                  ? '$allocated  +  ${ShiftModel.formatHours(shift.breakTime)} break'
                  : allocated,
              style: value,
            ),
            isDark,
          ),
          _row('Role', text(shift.role?.name), isDark),
          if (shift.hasPriority)
            _row('Priority', ShiftPriorityStars(priority: shift.priority, isDark: isDark), isDark),
          if (shift.hasSaleLine)
            _row('Sales Order', text(shift.saleLine?.name, empty: 'Non-Billable'), isDark),
          if (shift.hasWarranty && shift.partner != null)
            _row('Under Warranty', text(shift.underWarranty ? 'Yes' : 'No'), isDark),
          _row('Company', text(shift.company?.name), isDark, last: true),
        ],
      ),
    );
  }

  /// Builds one details row: a fixed-width [label] and the [child] value, spaced
  /// unless [last].
  Widget _row(String label, Widget child, bool isDark, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 116,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }

  /// Builds the overflow menu; entries (reset, complete, sign and view report,
  /// sales orders, show on map, delete) depend on the shift state, the user's role
  /// and available data.
  Widget _menu(ShiftModel shift, bool isDark) {
    final task = _task;
    final itemColor = isDark ? Colors.white : Colors.black87;
    PopupMenuItem<_Action> item(_Action value, String label) =>
        PopupMenuItem(
          value: value,
          child: Text(label, style: TextStyle(color: itemColor)),
        );
    final signed = task != null && task.isSigned;

    return PopupMenuButton<_Action>(
      position: PopupMenuPosition.under,
      icon: Icon(Icons.more_vert, color: isDark ? Colors.white : Colors.black),
      onSelected: (a) {
        switch (a) {
          case _Action.resetToDraft:
            _resetToDraft();
          case _Action.complete:
            _complete();
          case _Action.signReport:
            _signReport();
          case _Action.viewReport:
            _viewReport();
          case _Action.saleOrders:
            _openSaleOrders();
          case _Action.location:
            _showOnMap();
          case _Action.delete:
            _delete();
        }
      },
      itemBuilder: (_) => [
        if (_isManager && shift.state == ShiftState.scheduled)
          item(_Action.resetToDraft, 'Reset to Draft'),
        if (shift.canComplete) item(_Action.complete, 'Complete'),
        if (shift.showSignReport && shift.partner != null)
          item(
            _Action.signReport,
            signed ? 'Signed by ${task.signedBy}' : 'Sign Report',
          ),
        if (shift.showSignReport) item(_Action.viewReport, 'View Report'),
        if (_saleOrderCount > 0)
          item(
            _Action.saleOrders,
            _saleOrderCount == 1
                ? 'Sale Order'
                : 'Sale Orders ($_saleOrderCount)',
          ),
        if (shift.partnerAddress.isNotEmpty)
          item(_Action.location, 'Show on Map'),
        item(_Action.delete, 'Delete'),
      ],
    );
  }
}

/// The "Recorded" button of the web form: hours logged on this shift.
class _RecordedChip extends StatelessWidget {
  /// Recorded hours to display.
  final double hours;
  final bool isDark;
  /// Called when the chip is tapped; null makes it inert.
  final VoidCallback? onTap;
  const _RecordedChip({required this.hours, required this.isDark, this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedClock01,
              size: 18,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
            const SizedBox(width: 8),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Recorded',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
                Text(
                  ShiftModel.formatHours(hours),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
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

/// The Note tab: the shift's internal note as selectable text, or a placeholder
/// when empty.
class _NoteContent extends StatelessWidget {
  final String note;
  final bool isDark;
  const _NoteContent({required this.note, required this.isDark});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: note.isEmpty
          ? Text(
              'No note on this shift.',
              style: TextStyle(
                fontSize: 14,
                fontStyle: FontStyle.italic,
                color: isDark ? Colors.white38 : Colors.black38,
              ),
            )
          : SelectableText(
              note,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
    );
  }
}
