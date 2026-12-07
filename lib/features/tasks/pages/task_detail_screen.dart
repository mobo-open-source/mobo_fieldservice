import '../../../core/services/fsm_gateway.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/badges/task_status_colors.dart';
import '../model/task_model.dart';
import 'edit_task_screen.dart';
import 'package:provider/provider.dart';
import '../provider/task_provider.dart';
import '../../dashboard/provider/task_stats_provider.dart';
import '../../dashboard/provider/dashboard_task_provider.dart';
import '../services/task_service.dart';
import '../widgets/detail/task_detail_shimmer.dart';
import '../widgets/detail/task_hours_bottom_sheet.dart';
import '../widgets/detail/task_info_card.dart';
import '../widgets/detail/task_pill_tab.dart';
import '../widgets/detail/subtasks_content.dart';
import '../widgets/detail/info_content.dart';
import '../widgets/detail/description_content.dart';
import '../widgets/detail/timesheet_content.dart';
import '../widgets/detail/products_content.dart';
import 'package:mobo_feild_service/shared/widgets/snackbars/custom_snackbar.dart';
import '../../map/provider/map_provider.dart';
import 'sign_report_screen.dart';
import 'worksheet_screen.dart';
import 'report_viewer_screen.dart';
import 'task_sale_orders_screen.dart';
import '../services/sale_order_service.dart';
import '../services/task_product_service.dart';
import '../../../shared/widgets/signature/signature_capture_sheet.dart';
import 'package:mobo_feild_service/shared/widgets/loaders/loading_widget.dart';
import 'package:mobo_feild_service/shared/widgets/dialogs/common_dialog.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../shifts/pages/shift_detail_screen.dart';

/// Entry point for showing a task (or Odoo 20 visit) in detail.
///
/// It only chooses the page: [ShiftDetailScreen] when the server uses Odoo 20
/// Planning, otherwise the task detail page of this file.
class TaskDetailScreen extends StatelessWidget {
  /// The task to show.
  final TaskModel task;

  /// Opened from the running-timer notification: 'stop' or 'finish' starts
  /// that flow straight away (photo, then save / complete).
  final String? autoTimerAction;
  const TaskDetailScreen({super.key, required this.task, this.autoTimerAction});

  /// Every caller (lists, dashboard, map, the timer notification) opens this
  /// screen; on Odoo 20 a visit is a shift, so it shows the shift page.
  /// Odoo 17-19 get the task page below, unchanged.
  @override
  Widget build(BuildContext context) => FsmGateway.isPlanningCached
      ? ShiftDetailScreen(
          shiftId: task.id,
          initialTask: task,
          autoTimerAction: autoTimerAction,
        )
      : _TaskDetailView(task: task, autoTimerAction: autoTimerAction);
}

/// Task detail page for Odoo 17-19: info card, pill tabs (description,
/// timesheet, subtasks, products, other info), hours footer and an action menu.
/// Pops with the updated [TaskModel] when something changed, or null.
class _TaskDetailView extends StatefulWidget {
  /// The task to show; the state keeps its own, refreshed copy.
  final TaskModel task;
  /// Timer action requested by the notification (`stop` / `finish`), if any.
  final String? autoTimerAction;
  const _TaskDetailView({required this.task, this.autoTimerAction});

  @override
  State<_TaskDetailView> createState() => _TaskDetailScreenState();
}

/// State for [_TaskDetailView]: holds the current task and reloads it after
/// timers, timesheet edits, completion and edits.
class _TaskDetailScreenState extends State<_TaskDetailView> {
  /// Service used for the task Odoo calls.
  final _service = TaskService();
  /// The task being shown; replaced by fresh copies after each reload.
  late TaskModel _task;
  /// Whether a full reload is running (the body shows a shimmer).
  bool _isLoading = false;
  /// Timer action from the notification, kept until the info card has handled it.
  String? _pendingTimerAction;

  /// How many sale orders are linked to this task / visit (0 hides the
  /// "Sale Order" menu entry).
  int _saleOrderCount = 0;
  /// Index of the selected tab.
  int _tabIndex = 0;
  /// Controls the swipeable tab content.
  late final PageController _pageController;
  /// Bumped on every reload so the tab contents are rebuilt with fresh data.
  int _refreshKey = 0;
  /// Whether the task changed, so leaving returns it to the caller.
  bool _isUpdated = false;
  /// Message of the full-screen loading overlay; null hides the overlay.
  String? _overlayLoadingMessage;

  /// FSM feature flags — false until confirmed by settings fetch
  bool _showWarrantySection = false;
  bool _showWorksheetSection = false;

  @override
  void initState() {
    super.initState();
    _task = widget.task;
    _pendingTimerAction = widget.autoTimerAction;
    _pageController = PageController(initialPage: _tabIndex);
    _fetchFsmSettings();
    _loadSaleOrderCount();
  }

  /// Loads how many sale orders are linked to the task and rebuilds when it
  /// changed.
  Future<void> _loadSaleOrderCount() async {
    final count = await SaleOrderService().countLinkedOrders(_task.id);
    if (mounted && count != _saleOrderCount) {
      setState(() => _saleOrderCount = count);
    }
  }

  /// Opens the list of sale orders linked to the task.
  void _handleSaleOrders() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            TaskSaleOrdersScreen(taskId: _task.id, taskName: _task.name),
      ),
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// Animates the swipeable tab content to [index], keeping the pill tabs
  /// and the PageView in sync whichever one triggered the change.
  void _goToTab(int index) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeInOutCubic,
      );
    } else {
      setState(() => _tabIndex = index);
    }
  }

  /// Builds the ordered list of (label, content) tabs — Products is only
  /// included when the task allows it, so tab positions stay contiguous
  /// (0..n-1) for the pill tabs and the PageView to swipe through.
  List<_TaskTab> _buildTabs(bool isDark) {
    final showProducts =
        _task.allowMaterial &&
        !_task.hasTemplateAncestor &&
        !_task.hasProjectTemplate;

    return [
      _TaskTab(
        'Description',
        DescriptionContent(
          key: ValueKey('desc$_refreshKey'),
          task: _task,
          isDark: isDark,
        ),
      ),
      _TaskTab(
        'Timesheet',
        TimesheetContent(
          key: ValueKey('ts$_refreshKey'),
          task: _task,
          isDark: isDark,
          onChanged: _refreshTaskSilently,
        ),
      ),

      // Odoo 20 visits have no sub-tasks.
      if (!FsmGateway.isPlanningCached)
        _TaskTab(
          'Subtasks',
          SubtasksContent(
            key: ValueKey('sub$_refreshKey'),
            task: _task,
            isDark: isDark,
          ),
        ),
      if (showProducts)
        _TaskTab(
          'Products',
          ProductsContent(
            key: ValueKey('prod$_refreshKey'),
            task: _task,
            isDark: isDark,
          ),
        ),
      _TaskTab(
        'Other Info',
        InfoContent(
          key: ValueKey(_refreshKey),
          task: _task,
          isDark: isDark,
          showWarrantySection: _showWarrantySection,
          showWorksheetSection: _showWorksheetSection,
        ),
      ),
    ];
  }

  /// Loads the Field Service settings that decide whether the warranty and
  /// worksheet sections are shown.
  Future<void> _fetchFsmSettings() async {
    final settings = await _service.fetchFsmSettings();
    if (mounted) {
      setState(() {
        _showWarrantySection = settings.warrantyEnabled;
        _showWorksheetSection = settings.worksheetEnabled;
      });
    }
  }

  /// Reloads the task behind a full-screen shimmer, rebuilds the tabs and
  /// restores the selected tab. Used after the timer, completion, signing and
  /// pull-to-refresh.
  Future<void> _refresh() async {
    setState(() => _isLoading = true);
    final fresh = await _service.fetchTaskById(
      _task.id,
      includeWarranty: _showWarrantySection,
      includeWorksheet: _showWorksheetSection,
    );
    if (mounted) {
      setState(() {
        if (fresh != null) {
          _task = fresh;
          _isUpdated = true;
        }
        _refreshKey++;
        _isLoading = false;
      });
      _resyncPageToTabIndex();
      _loadSaleOrderCount();
    }
  }

  /// While `_isLoading` is true the body swaps to a full-screen shimmer,
  /// which unmounts the `PageView` entirely. When it remounts, its
  /// `PageController` re-attaches at `initialPage` (always 0, captured
  /// once in `initState`) instead of whatever page the user was actually
  /// on — so the pill tabs (driven by `_tabIndex`, which survives the
  /// remount) and the swiped-to page can end up disagreeing. Jump back to
  /// `_tabIndex` once the fresh `PageView` has attached.
  void _resyncPageToTabIndex() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(_tabIndex);
      }
    });
  }

  /// Re-syncs `_task` (in particular its computed `effective_hours`/
  /// `remaining_hours`) after a timesheet line is added/edited/deleted from
  /// within the Timesheet tab, without the full-screen loading shimmer or
  /// tab remount [_refresh] causes — those fields only ever live on the
  /// task record itself, so the Timesheet tab's own line list refreshing
  /// on its own was never enough to update the Allocated/Effective/
  /// Remaining Hours band below it.
  Future<void> _refreshTaskSilently() async {
    final fresh = await _service.fetchTaskById(
      _task.id,
      includeWarranty: _showWarrantySection,
      includeWorksheet: _showWorksheetSection,
    );
    if (!mounted || fresh == null) return;
    setState(() {
      _task = fresh;
      _isUpdated = true;
    });
    _loadSaleOrderCount();
  }

  /// Colour for the stage / status label [stage].
  Color _stageColor(String stage) => TaskStatusColors.forStage(stage);

  /// On Odoo 20, completing a visit also makes Odoo add a timesheet for the
  /// planned time (when timesheets are on). Say so, so it isn't a surprise
  /// next to the time already recorded with the timer.
  String _completionMessage() {
    const base = 'Are you sure you want to mark this task as done?';
    if (FsmGateway.isPlanningCached &&
        _task.displayTimesheetTimer &&
        _task.allocatedHours > 0) {
      final h = _task.allocatedHours;
      final text = h == h.roundToDouble() ? h.toInt().toString() : h.toStringAsFixed(1);
      return '$base\n\nOdoo will also add a timesheet for the planned time '
          '($text h) when the visit is completed, in addition to the time '
          'you recorded.';
    }
    return base;
  }

  /// Asks for confirmation, marks the task as done and refreshes the page, the
  /// task list and the dashboard. Shows the server's message if it fails and, when
  /// the server added a travel fee line, an info note about it.
  Future<void> _handleMarkAsDone() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: 'Mark as Done',
        message: _completionMessage(),
        icon: HugeIcons.strokeRoundedCheckmarkCircle02,
        topIconCentered: true,
        secondaryLabel: 'Cancel',
        onSecondary: () => Navigator.of(ctx).pop(false),
        primaryLabel: 'Confirm',
        onPrimary: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _isLoading = true);
    final result = await _service.markTaskAsDone(_task.id);
    if (!mounted) return;
    if (result == null) {
      setState(() => _isUpdated = true);
      context.read<TaskProvider>().fetchTasks();

      // The Dashboard's Active/Completed tiles and its task cards (under
      // New / In Progress / Done) are their own providers, kept alive in
      // the IndexedStack: tell both the task just moved from active to
      // done, or they keep their pre-completion numbers and badge.
      context.read<TaskStatsProvider>().refresh();
      context.read<DashboardTaskProvider>().refresh();
      await _refresh();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, 'Task marked as done');
      final note = TaskProductService.lastTravelFeeNote;
      if (note != null) {
        TaskProductService.lastTravelFeeNote = null;
        CustomSnackbar.showInfo(context, note);
      }
    } else {
      setState(() => _isLoading = false);
      _resyncPageToTabIndex();
      CustomSnackbar.showError(context, result);
    }
  }

  /// Pull-to-refresh: ask the server what it has again first (a module may
  /// have been installed meanwhile -- see OdooSessionManager.recheckServer).
  Future<void> _pullToRefresh() {
    OdooSessionManager.recheckServer();
    return _refresh();
  }

  /// Closes the page and asks the Map tab to jump to this task.
  void _handleLocation() {
    final mapProvider = Provider.of<MapProvider>(context, listen: false);
    mapProvider.setActiveHomeTab(3);

    // Switch to Map tab
    mapProvider.setPendingJumpTaskId(_task.id);

    // Queue the task ID to jump to
    Navigator.pop(context);

    // Close the detail screen
  }

  /// Odoo 20 Planning: the signature lives directly on the visit
  /// (`worksheet_signature`/`worksheet_signed_by`), captured natively on
  /// the technician's phone instead of 17-19's portal-webview hand-off.
  Future<void> _handleSignReportPlanning() async {
    if (_task.isSigned) {
      CustomSnackbar.showInfo(
        context,
        'This report was already signed by ${_task.signedBy}.',
      );
      return;
    }
    final result = await SignatureCaptureSheet.show(context);
    if (result == null || !mounted) return;
    setState(() => _overlayLoadingMessage = 'Saving signature...');
    final error = await _service.signVisit(
      _task.id,
      base64Png: result.base64Png,
      signedBy: result.signedBy,
    );
    if (!mounted) return;
    setState(() => _overlayLoadingMessage = null);
    if (error == null) {
      await _refresh();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, 'Signature saved');
    } else {
      CustomSnackbar.showError(context, error);
    }
  }

  /// Starts the report signing flow: native signature capture on Odoo 20,
  /// otherwise the customer signature page in a web view. Reloads the task
  /// afterwards because signing can change its report flags.
  Future<void> _handleSignReport() async {
    if (FsmGateway.isPlanningCached) return _handleSignReportPlanning();
    setState(() => _overlayLoadingMessage = 'Loading worksheet...');
    try {
      final result = await _service.fetchWorksheetPreviewUrl(_task.id);
      if (!mounted) return;
      setState(() => _overlayLoadingMessage = null);
      final signed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => SignReport(
            url: result.url,
            sessionId: result.sessionId,
            taskName: _task.name,
          ),
        ),
      );
      // Signing can change the task (report flags, state): reload it.
      if (mounted) {
        _refreshTaskSilently();
        if (signed == true) {
          CustomSnackbar.showSuccess(context, 'Report signed successfully');
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _overlayLoadingMessage = null);
        CustomSnackbar.showError(
          context,
          'Failed to load worksheet: ${e.toString()}',
        );
      }
    }
  }

  /// Converts a raw error string (already extracted from OdooException by the
  /// service layer) into a single clean, readable sentence for the user.
  String _cleanError(String raw) {
    final msg = raw
        .replaceAll('Exception: ', '')
        .replaceAll('OdooException: ', '')
        .trim();

    // Access / permission errors
    if (msg.toLowerCase().contains('access denied') ||
        msg.toLowerCase().contains('access error') ||
        msg.toLowerCase().contains('permission')) {
      return 'You do not have permission to perform this action.';
    }

    // Timesheet / linked-record block (RedirectWarning from Odoo)
    if (msg.toLowerCase().contains('timesheet')) {
      return 'This task has timesheet entries. Remove them first before deleting.';
    }

    // Generic foreign-key / cascade restriction
    if (msg.toLowerCase().contains('cannot delete') ||
        msg.toLowerCase().contains('restrict') ||
        msg.toLowerCase().contains('foreign key')) {
      return 'This task cannot be deleted because it is linked to other records.';
    }

    // Network / connectivity
    if (msg.toLowerCase().contains('socket') ||
        msg.toLowerCase().contains('no internet') ||
        msg.toLowerCase().contains('network') ||
        msg.toLowerCase().contains('timeout')) {
      return 'Network error. Please check your connection and try again.';
    }

    // Truncate anything still too long
    if (msg.length > 120) return '${msg.substring(0, 117)}…';

    return msg.isEmpty ? 'An unexpected error occurred.' : msg;
  }

  /// Asks for confirmation, archives the task, updates the list and dashboard
  /// and closes the page.
  Future<void> _handleArchive() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: 'Archive Task',
        message:
            'This task will be archived and hidden from your active task list. You can unarchive it later from Odoo.',
        icon: HugeIcons.strokeRoundedArchive,
        topIconCentered: true,
        secondaryLabel: 'Cancel',
        onSecondary: () => Navigator.of(ctx).pop(false),
        primaryLabel: 'Archive',
        onPrimary: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _overlayLoadingMessage = 'Archiving task...');
    final error = await _service.archiveTask(_task.id);
    if (!mounted) return;
    setState(() => _overlayLoadingMessage = null);

    if (error == null) {
      context.read<TaskProvider>().removeTaskFromMemory(_task.id);

      // Archiving drops this task out of every dashboard tile's domain
      // (they all implicitly filter active=true) -- same staleness gap
      // as marking a task done, so it needs the same refresh.
      // The Dashboard's counts and its task cards (both kept alive in the
      // IndexedStack) follow the change.
      context.read<TaskStatsProvider>().refresh();
      context.read<DashboardTaskProvider>().refresh();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, 'Task archived successfully');
      Navigator.pop(context, null);
    } else {
      CustomSnackbar.showError(context, _cleanError(error));
    }
  }

  /// Unarchives the task, refreshes the list and dashboard and closes the page
  /// returning the updated task.
  Future<void> _handleUnarchive() async {
    setState(() => _overlayLoadingMessage = 'Unarchiving task...');
    final error = await _service.unarchiveTask(_task.id);
    if (!mounted) return;
    setState(() => _overlayLoadingMessage = null);

    if (error == null) {
      setState(() {
        _task = _task.copyWith(active: true);
        _isUpdated = true;
      });
      // Re-fetch the list respecting whatever filter/search is currently
      // active there — a plain in-memory patch can't tell whether this
      // task should now disappear (viewing the Archived filter) or
      // reappear (viewing the default active list).
      context.read<TaskProvider>().fetchTasks();
      // The Dashboard's counts and its task cards (both kept alive in the
      // IndexedStack) follow the change.
      context.read<TaskStatsProvider>().refresh();
      context.read<DashboardTaskProvider>().refresh();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, 'Task unarchived successfully');
      Navigator.pop(context, _task);
    } else {
      CustomSnackbar.showError(context, _cleanError(error));
    }
  }

  /// Asks for confirmation, permanently deletes the task, updates the list and
  /// dashboard and closes the page.
  Future<void> _handleDelete() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => CommonDialog(
        title: 'Delete Task',
        message:
            'This action is permanent and cannot be undone. Are you sure you want to delete this task?',
        icon: HugeIcons.strokeRoundedDelete02,
        topIconCentered: true,
        destructivePrimary: true,
        secondaryLabel: 'Cancel',
        onSecondary: () => Navigator.of(ctx).pop(false),
        primaryLabel: 'Delete',
        onPrimary: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _overlayLoadingMessage = 'Deleting task...');
    final error = await _service.deleteTask(_task.id);
    if (!mounted) return;
    setState(() => _overlayLoadingMessage = null);

    if (error == null) {
      context.read<TaskProvider>().removeTaskFromMemory(_task.id);
      // The Dashboard's counts and its task cards (both kept alive in the
      // IndexedStack) follow the change.
      context.read<TaskStatsProvider>().refresh();
      context.read<DashboardTaskProvider>().refresh();
      if (!mounted) return;
      CustomSnackbar.showSuccess(context, 'Task deleted successfully');
      Navigator.pop(context, null);
    } else {
      CustomSnackbar.showError(context, _cleanError(error));
    }
  }

  /// Downloads the report PDF and shows it in the in-app viewer.
  Future<void> _handleViewReport() async {
    setState(() => _overlayLoadingMessage = 'Loading report...');
    try {
      final file = await _service.downloadTaskReport(_task.id);
      if (!mounted) return;
      setState(() => _overlayLoadingMessage = null);
      if (file == null) throw Exception('Could not download report file.');
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ReportViewerScreen(file: file, title: _task.name),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _overlayLoadingMessage = null);
        CustomSnackbar.showError(
          context,
          'Failed to load report: ${e.toString().replaceAll('Exception: ', '')}',
        );
      }
    }
  }

  /// Builds the app bar (worksheet, edit and overflow actions), the fixed hours
  /// footer in portrait, and the portrait or landscape body, with a loading
  /// overlay on top while an action runs.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Done / Cancelled by the task's state, as Odoo's form badge shows it.
    final stageColor = _stageColor(_task.statusLabel);
    final cardBg = isDark ? AppColors.cardDark : Colors.white;
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.07),
      blurRadius: 14,
      offset: const Offset(0, 4),
    );

    final tabs = _buildTabs(isDark);
    if (_tabIndex >= tabs.length) {
      _tabIndex = tabs.length - 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController.hasClients) {
          _pageController.jumpToPage(_tabIndex);
        }
      });
    }

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              onPressed: () =>
                  Navigator.pop(context, _isUpdated ? _task : null),
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedArrowLeft01,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            title: Text(
              'Task Details',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            actions: [
              if ((_task.isFsm || _task.partnerId != null) &&
                  _task.allowWorksheets &&
                  _task.worksheetTemplateId != null &&
                  !_task.hasTemplateAncestor &&
                  !_task.hasProjectTemplate)
                IconButton(
                  padding: EdgeInsets.zero,
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedTask02,
                    color: isDark ? Colors.white54 : Colors.black54,
                  ),
                  onPressed: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => WorksheetScreen(
                          taskId: _task.id,
                          taskName: _task.name,
                        ),
                      ),
                    );
                  },
                ),

              IconButton(
                padding: EdgeInsets.zero,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedPencilEdit02,
                  color: isDark ? Colors.white54 : Colors.black54,
                ),
                onPressed: () async {
                  final provider = context.read<TaskProvider>();
                  final updated = await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => EditTaskScreen(task: _task),
                    ),
                  );
                  if (!mounted) return;
                  if (updated is TaskModel) {
                    setState(() {
                      _task = updated;
                      _isUpdated = true;
                      _refreshKey++;
                    });
                    provider.updateTaskInMemory(updated);
                  }
                },
              ),
              _TaskActionMenu(
                task: _task,
                isDark: isDark,
                onMarkAsDone: _handleMarkAsDone,
                onSignReport: _handleSignReport,
                onViewReport: _handleViewReport,
                onSaleOrders: _handleSaleOrders,
                saleOrderCount: _saleOrderCount,
                onLocation: _handleLocation,
                onArchive: _handleArchive,
                onUnarchive: _handleUnarchive,
                onDelete: _handleDelete,
              ),
              const SizedBox(width: 8),
            ],
            systemOverlayStyle: isDark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
          ),

          // Allocated/Effective/Total/Remaining Hours band — a fixed footer via
          // `bottomNavigationBar`, NOT `Scaffold.bottomSheet` (a floating
          // overlay that can end up overlapping/hiding body content) and NOT
          // a scrollable `body` child (which would scroll away with the tab
          // content instead of staying put). `bottomNavigationBar` is a real
          // Scaffold layout slot — it automatically reserves exactly its own
          // height from `body`, so it always stays fixed at the bottom with
          // no overlap and no manual height estimation.
          //
          // Landscape instead embeds it as a card in the left pane (see
          // `_buildLandscapeBody`) — the same move the main bottom nav bar
          // already makes off the screen edge into a left-side rail, so a
          // full-width footer here doesn't cut across the two-pane layout.
          bottomNavigationBar:
              MediaQuery.of(context).orientation == Orientation.landscape
              ? null
              : (_isLoading
                    ? TaskHoursBottomSheetShimmer(isDark: isDark)
                    : TaskHoursBottomSheet(task: _task, isDark: isDark)),
          body: SafeArea(top: false, child: _isLoading
              ? TaskDetailShimmer(isDark: isDark)
              : (MediaQuery.of(context).orientation == Orientation.landscape
                    ? _buildLandscapeBody(
                        isDark,
                        stageColor,
                        cardBg,
                        shadow,
                        tabs,
                      )
                    : _buildPortraitBody(
                        isDark,
                        stageColor,
                        cardBg,
                        shadow,
                        tabs,
                      ))),
        ),
        if (_overlayLoadingMessage != null)
          LoadingWidget(message: _overlayLoadingMessage, overlay: true),
      ],
    );
  }

  /// Portrait: info card, then pill tabs, then the tab content card, all
  /// stacked in one scrollable column -- unchanged from before landscape
  /// got its own layout.
  Widget _buildPortraitBody(
    bool isDark,
    Color stageColor,
    Color cardBg,
    BoxShadow shadow,
    List<_TaskTab> tabs,
  ) {
    return RefreshIndicator(
      onRefresh: _pullToRefresh,
      color: primaryColor,
      // The whole page (info card, pill tabs, and the tab card below) is
      // ONE scrollable — previously the tab card used `Expanded` to fill
      // whatever space was left under a non-scrolling top section, so on
      // a short screen (or a taller-than-usual info card) that leftover
      // space could shrink to almost nothing, squeezing the tab card up
      // behind the fixed Hours bar with no way to reach it. Now, if
      // everything doesn't fit, the page just scrolls.
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TaskInfoCard(
                    task: _task,
                    isDark: isDark,
                    stageColor: stageColor,
                    onTimerSaved: _refresh,
                    onVisitStarted: _refresh,
                    onCompleteVisit: _handleMarkAsDone,
                    autoAction: _pendingTimerAction,
                    onAutoActionHandled: () => _pendingTimerAction = null,
                  ),
                  const SizedBox(height: 16),
                  _buildPillTabsRow(isDark, tabs),
                  const SizedBox(height: 12),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Container(
                width: double.infinity,
                height: MediaQuery.of(context).size.height * 0.45,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [shadow],
                ),
                child: _buildTabPageView(tabs),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Landscape: a wide screen has room to show the details and the tab
  /// area side by side instead of forcing them into one tall scroll that
  /// mostly just hides one below the other — details on the left, pill
  /// tabs + their content on the right.
  Widget _buildLandscapeBody(
    bool isDark,
    Color stageColor,
    Color cardBg,
    BoxShadow shadow,
    List<_TaskTab> tabs,
  ) {
    final dividerColor = isDark
        ? AppColors.elevatedDark
        : AppColors.inputFillLight;

    return RefreshIndicator(
      onRefresh: _pullToRefresh,
      color: primaryColor,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TaskInfoCard(
                      task: _task,
                      isDark: isDark,
                      stageColor: stageColor,
                      onTimerSaved: _refresh,
                    onVisitStarted: _refresh,
                    onCompleteVisit: _handleMarkAsDone,
                    autoAction: _pendingTimerAction,
                    onAutoActionHandled: () => _pendingTimerAction = null,
                    ),
                    const SizedBox(height: 16),
                    TaskHoursBottomSheet(
                      task: _task,
                      isDark: isDark,
                      isEmbedded: true,
                    ),
                  ],
                ),
              ),
            ),
            VerticalDivider(width: 1, thickness: 1, color: dividerColor),
            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildPillTabsRow(isDark, tabs),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      height: MediaQuery.of(context).size.height * 0.65,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [shadow],
                      ),
                      child: _buildTabPageView(tabs),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Pill tabs — tapping animates the PageView below, swiping the PageView
  /// updates these in turn. Shared by both the portrait and landscape body
  /// layouts so the two can never drift out of sync.
  Widget _buildPillTabsRow(bool isDark, List<_TaskTab> tabs) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < tabs.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            TaskPillTab(
              label: tabs[i].label,
              selected: _tabIndex == i,
              isDark: isDark,
              onTap: () => _goToTab(i),
            ),
          ],
        ],
      ),
    );
  }

  /// The swipeable tab content itself — shared by both body layouts.
  Widget _buildTabPageView(List<_TaskTab> tabs) {
    return PageView.builder(
      controller: _pageController,
      physics: const BouncingScrollPhysics(),
      onPageChanged: (i) => setState(() => _tabIndex = i),
      itemCount: tabs.length,
      // Builder (not a `children:` list) so a tab's data fetch only kicks
      // off once it's actually swiped to, instead of every tab fetching
      // at once on open and competing with the swipe animation.
      itemBuilder: (context, i) =>
          RepaintBoundary(child: SingleChildScrollView(child: tabs[i].content)),
    );
  }
}

/// One swipeable tab: its pill label paired with its page content.
class _TaskTab {
  /// Text of the pill tab.
  final String label;
  /// Page shown when the tab is selected.
  final Widget content;
  const _TaskTab(this.label, this.content);
}

/// Actions available in the overflow menu of the task detail page.
enum _TaskAction {
  signReport,
  viewReport,
  saleOrder,
  markAsDone,
  location,
  archive,
  unarchive,
  delete,
}

/// Overflow menu of the task detail page. Entries are shown or hidden based on
/// the task's flags (report signing / viewing, "Mark as Done", archive state)
/// and the number of linked sale orders.
class _TaskActionMenu extends StatelessWidget {
  /// The task the menu acts on.
  final TaskModel task;
  /// Whether the dark theme is active.
  final bool isDark;
  /// Called for "Mark as Done".
  final VoidCallback onMarkAsDone;
  /// Called for "Sign Report".
  final VoidCallback onSignReport;
  /// Called for "View Report".
  final VoidCallback onViewReport;
  /// Called for the sale orders entry.
  final VoidCallback onSaleOrders;
  /// Number of linked sale orders; the entry is hidden when 0.
  final int saleOrderCount;
  /// Called for "Location".
  final VoidCallback onLocation;
  /// Called for "Archive".
  final VoidCallback onArchive;
  /// Called for "Unarchive".
  final VoidCallback onUnarchive;
  /// Called for "Delete".
  final VoidCallback onDelete;

  const _TaskActionMenu({
    required this.task,
    required this.isDark,
    required this.onMarkAsDone,
    required this.onSignReport,
    required this.onViewReport,
    required this.onSaleOrders,
    required this.saleOrderCount,
    required this.onLocation,
    required this.onArchive,
    required this.onUnarchive,
    required this.onDelete,
  });

  /// Builds the popup menu button with the entries that apply to [task]. A
  /// signed report shows a disabled "Signed by" line instead of "Sign Report",
  /// and the archive entry is omitted on Odoo 20.
  @override
  Widget build(BuildContext context) {
    final showSignReport =
        task.displaySignReport &&
        !task.hasTemplateAncestor &&
        !task.hasProjectTemplate;
    final showSendReport =
        task.displaySendReport &&
        !task.hasTemplateAncestor &&
        !task.hasProjectTemplate;

    // Odoo has two independently-computed "Mark as Done" flags
    // (`_primary`/`_secondary` -- see TaskModel.showMarkAsDone for which
    // one is active in which timesheet state); this app has one action
    // item, so it shows whenever either of Odoo's would.
    final showMarkAsDone = task.showMarkAsDone;

    return PopupMenuButton<_TaskAction>(
      color: isDark ? AppColors.cardDark : Colors.white,
      icon: Icon(
        Icons.more_vert,
        size: 20,
        color: isDark ? Colors.white54 : Colors.black,
      ),
      onSelected: (action) {
        switch (action) {
          case _TaskAction.signReport:
            onSignReport();
          case _TaskAction.saleOrder:
            onSaleOrders();
          case _TaskAction.viewReport:
            onViewReport();
          case _TaskAction.markAsDone:
            onMarkAsDone();
          case _TaskAction.location:
            onLocation();
          case _TaskAction.archive:
            onArchive();
          case _TaskAction.unarchive:
            onUnarchive();
          case _TaskAction.delete:
            onDelete();
        }
      },
      itemBuilder: (_) => [
        if (showSignReport && task.isSigned)
          PopupMenuItem<_TaskAction>(
            enabled: false,
            child: Row(
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                  color: Colors.green,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Signed by ${task.signedBy}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ),
              ],
            ),
          )
        else if (showSignReport)
          PopupMenuItem(
            value: _TaskAction.signReport,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedFile02,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  'Sign Report',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        if (saleOrderCount > 0)
          PopupMenuItem(
            value: _TaskAction.saleOrder,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedInvoice01,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  saleOrderCount > 1
                      ? 'Sale Orders ($saleOrderCount)'
                      : 'Sale Order',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        if (showSendReport)
          PopupMenuItem(
            value: _TaskAction.viewReport,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedView,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  'View Report',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        if (showMarkAsDone)
          PopupMenuItem(
            value: _TaskAction.markAsDone,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  'Mark as Done',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        PopupMenuItem(
          value: _TaskAction.location,
          child: Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedLocation01,
                color: isDark ? Colors.white70 : Colors.black87,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text(
                'Location',
                style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              ),
            ],
          ),
        ),
        if (FsmGateway.isPlanningCached)
          const PopupMenuItem<_TaskAction>(
            enabled: false,
            height: 0,
            child: SizedBox.shrink(),
          )
        else if (task.active)
          PopupMenuItem(
            value: _TaskAction.archive,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedArchive,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  'Archive',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          )
        else
          PopupMenuItem(
            value: _TaskAction.unarchive,
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedUnarchive03,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
                const SizedBox(width: 10),
                Text(
                  'Unarchive',
                  style: TextStyle(
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        PopupMenuItem(
          value: _TaskAction.delete,
          child: Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedDelete02,
                color: AppColors.statusRed,
                size: 18,
              ),
              const SizedBox(width: 10),
              Text('Delete', style: TextStyle(color: AppColors.statusRed)),
            ],
          ),
        ),
      ],
    );
  }
}
