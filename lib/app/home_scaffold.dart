import '../shared/widgets/avatars/profile_avatar.dart';
import 'package:mobo_feild_service/shared/helper/timer_switch.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shimmer/shimmer.dart';
import 'package:provider/provider.dart';

import '../core/const/app_colors.dart';
import '../core/services/dropdown_cache_service.dart';
import '../core/services/odoo_session_manager.dart';
import '../core/services/connectivity_service.dart';
import '../core/services/timer_notification_service.dart';
import '../features/tasks/pages/task_detail_screen.dart';
import '../features/tasks/services/task_service.dart';
import '../core/services/database_expiry_service.dart';
import '../core/services/timesheet_availability_service.dart';
import '../shared/widgets/dialogs/access_denied_dialog.dart';
import '../shared/widgets/global_network_banner.dart';
import '../features/dashboard/provider/timesheet_provider.dart';
import '../features/dashboard/services/timesheet_service.dart';
import '../features/dashboard/widget/project_picker_sheet.dart';
import '../features/timesheet/pages/add_timesheet_screen.dart';
import '../features/timesheet/provider/timesheet_list_provider.dart';
import '../shared/widgets/snackbars/custom_snackbar.dart' show CustomSnackbar;
import '../features/dashboard/pages/dashboard_screen.dart';
import '../features/dashboard/provider/check_in_provider.dart';
import '../features/dashboard/provider/dashboard_task_provider.dart';
import '../features/dashboard/provider/task_stats_provider.dart';
import '../features/homescreen.dart';
import '../features/map/pages/map_screen.dart';
import '../features/map/provider/map_provider.dart';
import '../features/tasks/pages/task_list_screen.dart';
import '../features/tasks/pages/create_task_screen.dart';
import '../features/tasks/provider/task_provider.dart';
import '../features/tasks/model/task_filter.dart';
import '../features/employee/pages/employee_list_screen.dart';
import '../features/employee/provider/employee_provider.dart';
import '../features/review/services/review_service.dart';

import '../features/profile/pages/profile_screen.dart';
import '../features/profile/providers/profile_provider.dart';

import '../core/routing/page_transition.dart';
import '../features/company/providers/company_provider.dart';
import '../features/company/widgets/company_selector_widget.dart';
import '../shared/widgets/navigation/app_bottom_nav.dart';
import '../shared/widgets/avatars/initials_avatar.dart';
import '../shared/widgets/snackbars/custom_snackbar.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

class HomeScaffold extends StatefulWidget {
  const HomeScaffold({super.key});
  @override
  State<HomeScaffold> createState() => _HomeScaffoldState();
}

class _HomeScaffoldState extends State<HomeScaffold>
    with WidgetsBindingObserver {
  bool _isStockUser = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Running-timer notification: open the task it points at (also handles
    // the app having been started by tapping it).
    TimerNotificationService.instance.pendingIntent.addListener(
      _onTimerNotification,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _onTimerNotification());


    /// Start connectivity/internet monitoring and seed current server URL
    ConnectivityService.instance.startMonitoring();
    OdooSessionManager.getCurrentSession().then((session) {
      ConnectivityService.instance.setCurrentServerUrl(session?.serverUrl);
      if (mounted) {
        setState(() {
          _isStockUser = session?.isStockUser ?? false;
        });
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ReviewService().checkAndShowRating(context);
    });

    // Warm all dropdown caches in the background so forms open instantly
    DropdownCacheService.instance.preloadAll().ignore();

    /// Ensure ProfileProvider fetches user data on app start
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        context.read<CompanyProvider>().initialize();

        /// Show the last-known cached name/avatar instantly (e.g. after an
        /// app restart) instead of the greeting card/appbar sitting on the
        /// placeholder icon until the network round-trip below completes.
        final profileProvider = context.read<ProfileProvider>();
        await profileProvider.loadCachedUser();
        if (mounted) profileProvider.fetchUserProfile();
      }
    });
  }

  @override
  void dispose() {
    TimerNotificationService.instance.pendingIntent.removeListener(
      _onTimerNotification,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Opens the task behind a tapped running-timer notification. "Stop work"
  /// / "Finish task" start that flow on the task page (both need a photo).
  Future<void> _onTimerNotification() async {
    final service = TimerNotificationService.instance;
    final intent = service.pendingIntent.value;
    if (intent == null || !mounted) return;
    service.pendingIntent.value = null;

    final task = await TaskService().fetchTaskById(intent.taskId);
    if (task == null || !mounted) {
      if (mounted) {
        CustomSnackbar.showError(context, 'Could not open the running task.');
      }
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TaskDetailScreen(
          task: task,
          autoTimerAction: intent.action == 'open' ? null : intent.action,
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      /// The bottom-nav tabs are kept alive in an IndexedStack, so a search
      /// field focused on a background tab (Task/Assignees/Map) would still
      /// hold IME focus when the app is backgrounded — reattaching the
      /// keyboard on resume even though the visible tab is Dashboard. Drop
      /// focus before backgrounding so no hidden field can reclaim it later.
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (state == AppLifecycleState.resumed) {
      _validateSession();

      /// Refresh profile data (including avatar) when app resumes
      if (mounted) {
        context.read<ProfileProvider>().fetchUserProfile(forceRefresh: true);

        /// A transient RPC hiccup on the very first load leaves this
        /// uninitialized (see TaskStatsService._count) instead of stuck on
        /// wrong zeros -- retry here so backgrounding and foregrounding the
        /// app (common right after a fresh login) self-heals it instead of
        /// requiring a manual pull-to-refresh.
        final taskStats = context.read<TaskStatsProvider>();
        if (!taskStats.isInitialized) {
          taskStats.fetch();
        }

        /// Same self-heal, for the Timer/Manual Recording options — see
        /// TimesheetAvailabilityService for why a negative result is never
        /// cached, and its `availableNotifier` for how this one recheck
        /// reaches every FAB/card that's been kept alive the whole time.
        TimesheetAvailabilityService.isAvailable();
      }
    }
  }

  Future<void> _validateSession() async {
    try {
      if (!mounted) return;
      final isValid = await OdooSessionManager.isSessionValid();
      if (!mounted) return;
      if (!isValid) {
        Navigator.of(
          context,
        ).pushNamedAndRemoveUntil('/server_setup', (route) => false);
        return;
      }

      // Database-expiry backstop: Odoo only starts refusing NEW logins
      // once a database is truly expired, so without this a user already
      // inside the app on a session established before that point would
      // keep working right up until their next login attempt — checked on
      // every foreground resume, same as the access check below. Shown
      // inline on Server Setup (like every other error there), not as a
      // snackbar.
      if (await DatabaseExpiryService.enforceOnActiveSession()) {
        if (!mounted) return;
        Navigator.of(context).pushNamedAndRemoveUntil(
          '/server_setup',
          (route) => false,
          arguments: {'initialErrorMessage': DatabaseExpiredException.message},
        );
        return;
      }

      // Backstop for the one path no login screen can cover: access being
      // revoked (e.g. downgraded to a portal user) *after* the session was
      // already saved and the app kept running in the background. This is
      // the same check every sign-in path already runs before letting the
      // user in — running it again here on every foreground resume is what
      // catches a mid-session revocation instead of only ever checking once
      // at login time.
      final accessError = await OdooSessionManager.checkCurrentSessionAccess();
      if (accessError != null) {
        await OdooSessionManager.logout();
        if (!mounted) return;
        // Show the dialog on THIS still-mounted screen and wait for it to
        // be dismissed before navigating away — HomeScaffold gets disposed
        // once `/server_setup` replaces it, so a post-navigation
        // postFrameCallback here would be racing against its own context
        // going away and could end up silently not showing at all.
        await showAccessDeniedDialog(context, accessError);
        if (!mounted) return;
        Navigator.of(
          context,
        ).pushNamedAndRemoveUntil('/server_setup', (route) => false);
        return;
      }

      if (mounted) {
        /// Refresh permission check on resume
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null && session.isStockUser != _isStockUser) {
          setState(() {
            _isStockUser = session.isStockUser;
          });
        }
      }
    } catch (e) {}
  }

  static const List<String> _titles = [
    'Dashboard',
    'Task',
    'Assignees',
    'Map',
    'Time sheet',
  ];

  final List<Widget> _screens = const [
    DashboardScreen(),
    TaskListScreen(),
    AssigneeListScreen(),
    MapScreen(),
    Homescreen(),
  ];

  @override
  Widget build(BuildContext context) {
    /// CompanyProvider is now provided globally in main.dart
    ///
    /// Switching bottom-nav tabs (e.g. tapping a Task Overview count card,
    /// which jumps straight to the Task tab) never pushes a route — it's
    /// all one IndexedStack — so there was nothing on the Navigator stack
    /// for the system back gesture to pop once you'd arrived that way,
    /// and it fell through to closing the app instead. Back now returns to
    /// the Dashboard tab first, like every other bottom-nav app, and only
    /// behaves like a normal back (exits) once already on Dashboard.
    final activeHomeTab = context.watch<MapProvider>().activeHomeTab;
    return PopScope(
      canPop: activeHomeTab == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        context.read<MapProvider>().setActiveHomeTab(0);
      },
      child: Scaffold(body: _buildScreenWithAppBar(Container())),
    );
  }

  Widget _buildScreenWithAppBar(Widget screen) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Consumer<MapProvider>(
      builder: (context, mapProvider, _) {
        final activeIndex = mapProvider.activeHomeTab;
        final isLandscape =
            MediaQuery.of(context).orientation == Orientation.landscape;

        void onTabSelected(int i) {
          FocusManager.instance.primaryFocus?.unfocus();

          /// TaskProvider is one shared instance for the whole app,
          /// so a filter a dashboard tile applied (e.g. tapping
          /// "Completed" sets {myTasks, closedTasks} before
          /// switching tabs) stays selected indefinitely -- even
          /// after leaving and coming back to this tab later via
          /// its own bottom-nav icon. That's what made the task
          /// list look like it "didn't match" the dashboard's
          /// counts even once the counts and domains themselves
          /// were already correct: the list was still silently
          /// filtered down to whatever an earlier tile tap left
          /// behind. Arriving at the Task tab through its own icon
          /// (as opposed to a tile's deliberate, just-applied
          /// filter) should always land on the same default view
          /// as the "Assigned" tile. Guarded on an actual tab
          /// change so re-tapping the already-open Task tab never
          /// clobbers filters picked from its own filter sheet.
          if (i == 1 && i != activeIndex) {
            context.read<TaskProvider>().setFilters({
              TaskFilterBy.myTasks,
            });
          }

          mapProvider.setActiveHomeTab(i);
        }

        final pages = IndexedStack(index: activeIndex, children: _screens);

        return Scaffold(
          appBar: AppBar(
            elevation: 0,
            automaticallyImplyLeading: false,
            title: Text(
              _titles[activeIndex],
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            actions: _buildProfileActions(context),
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            foregroundColor: Theme.of(context).primaryColor,
            centerTitle: false,
            surfaceTintColor: Colors.transparent,
          ),

          /// Landscape moves the tab bar to a rail on the left (same move
          /// most apps make — GitHub's included — once rotating gives up
          /// height but gains width a bottom strip can't use) instead of
          /// leaving the bottom bar squeezed under a now-short, wide
          /// screen. Portrait is untouched below.
          body: isLandscape
              // Keep the rail and content clear of a camera cut-out / the
              // gesture bar when the phone is turned sideways.
              ? SafeArea(top: false, child: Row(
                  children: [
                    AppNavigationRail(
                      currentIndex: activeIndex,
                      onTabSelected: onTabSelected,
                    ),
                    const VerticalDivider(width: 1, thickness: 1),
                    Expanded(
                      child: Column(
                        children: [
                          const GlobalNetworkBanner(),
                          Expanded(child: pages),
                        ],
                      ),
                    ),
                  ],
                ))
              : pages,
          floatingActionButton: activeIndex == 0
              ? const _DashboardFab()
              : activeIndex == 1
              ? FloatingActionButton(
                  onPressed: () async {
                    final provider = context.read<TaskProvider>();
                    final taskStats = context.read<TaskStatsProvider>();
                    final created = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const CreateTaskScreen(),
                      ),
                    );
                    if (created == true && mounted) {
                      provider.refresh();
                      taskStats.refresh();
                    }
                  },
                  backgroundColor: primaryColor,
                  foregroundColor: Colors.white,
                  elevation: 4,
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedTaskAdd01,
                    color: Colors.white,
                    size: 26,
                  ),
                )
              : activeIndex == 4
              ? const _TimesheetFab()
              : null,
          bottomNavigationBar: isLandscape
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const GlobalNetworkBanner(),
                    AppBottomNav(
                      currentIndex: activeIndex,
                      onTabSelected: onTabSelected,
                    ),
                  ],
                ),
        );
      },
    );
  }

  List<Widget> _buildProfileActions(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return [
      /// Company selector
      CompanySelectorWidget(
        onCompanyChanged: () async {
          if (!mounted) return;

          final companyName =
              context
                  .read<CompanyProvider>()
                  .selectedCompany?['name']
                  ?.toString() ??
              'company';

          final checkIn = context.read<CheckInProvider>();
          final taskStats = context.read<TaskStatsProvider>();
          final dashTasks = context.read<DashboardTaskProvider>();
          final tasks = context.read<TaskProvider>();
          final employees = context.read<AssigneeProvider>();
          final mapProv = context.read<MapProvider>();
          final timesheetList = context.read<TimesheetListProvider>();
          final profile = context.read<ProfileProvider>();

          /// Clear stale data immediately — shimmer shows while fresh data loads
          checkIn.reset();
          taskStats.reset();
          dashTasks.reset();
          tasks.reset();
          employees.reset();
          timesheetList.reset();
          mapProv.resetTab();

          /// Reload all data sources for the new company/account.
          /// tasks/employees/timesheetList reset() triggers their screen listeners
          /// to auto-call init()/fetchAssignees()/init() from Odoo.
          mapProv.refresh();
          unawaited(
            Future.wait([
              checkIn.init(),
              taskStats.fetch(),
              dashTasks.refresh(),

              /// `res.users.employee_id` is computed per active company
              /// (`hr.employee` search filters on `company_id = env.company`),
              /// so job_title/work_phone/private address all belong to
              /// whichever `hr.employee` the OLD company resolved to. Without
              /// this refresh, ProfileProvider keeps serving that stale
              /// employee_id after the switch, and an edit made afterwards
              /// would write straight into the previous company's employee
              /// record instead of the one now active.
              profile.fetchUserProfile(forceRefresh: true),
            ]),
          );

          if (!mounted) return;
          CustomSnackbar.showSuccess(context, 'Switched to $companyName');
        },
      ),
      Container(
        margin: const EdgeInsets.only(right: 8),
        child: Consumer<ProfileProvider>(
          builder: (context, profileProvider, child) {
            final userAvatar = profileProvider.userAvatar;
            final isLoading = profileProvider.isLoading && userAvatar == null;

            return IconButton(
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: isLoading
                    ? SizedBox(
                        key: const ValueKey('avatar_loading'),
                        width: 32,
                        height: 32,
                        child: Shimmer.fromColors(
                          baseColor: isDark
                              ? Colors.grey[700]!
                              : Colors.grey[300]!,
                          highlightColor: isDark
                              ? Colors.grey[600]!
                              : Colors.grey[200]!,
                          child: Container(
                            decoration: BoxDecoration(
                              color: isDark ? Colors.grey[800] : Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      )
                    : ProfileAvatar(
                        key: const ValueKey('avatar_ready'),
                        bytes: userAvatar,
                        name: profileProvider.userData?['name']?.toString(),
                        diameter: 32,
                      ),
              ),
              onPressed: () async {
                final provider = context.read<ProfileProvider>();
                await Navigator.push(
                  context,
                  dynamicRoute(context, const ProfileScreen()),
                );
                if (mounted) {
                  provider.fetchUserProfile(forceRefresh: true);
                }
              },
            );
          },
        ),
      ),
    ];
  }
}

class _DashboardFab extends StatefulWidget {
  const _DashboardFab();

  @override
  State<_DashboardFab> createState() => _DashboardFabState();
}

class _DashboardFabState extends State<_DashboardFab> {
  bool _open = false;
  bool _isStarting = false;
  final _service = TimesheetService();

  @override
  void initState() {
    super.initState();
    TimesheetAvailabilityService.isAvailable();
  }

  void _toggle() => setState(() => _open = !_open);
  void _close() => setState(() => _open = false);

  Future<void> _onStartTimer() async {
    _close();
    final task = await ProjectPickerSheet.show(context);
    if (task == null || !mounted) return;

    setState(() => _isStarting = true);

    final timerProv = context.read<TimesheetProvider>();

    // Another timer is running: ask whether to save or discard it first.
    if (!await TimerSwitch.resolve(context, timerProv, newTaskId: task.id)) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    final timesheetId = await _service.startTimer(task.id);
    if (!mounted) return;

    if (timesheetId == null) {
      setState(() => _isStarting = false);
      final message =
          TimesheetService.lastError ?? 'Could not start timer. Please try again.';
      if (TimesheetService.lastErrorIsInfo) {
        CustomSnackbar.showInfo(context, message);
      } else {
        CustomSnackbar.showError(context, message);
      }
      return;
    }

    timerProv.startGlobalTimer(task, timesheetId);
    final note = await TimesheetService.noTaskLinkNote();
    setState(() => _isStarting = false);
    if (mounted) {
      CustomSnackbar.showSuccess(
        context,
        note == null
            ? 'Timer started on "${task.name}"'
            : 'Timer started on "${task.name}". $note',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTimerRunning = context.watch<TimesheetProvider>().isTimerRunning;

    return ValueListenableBuilder<bool>(
      valueListenable: TimesheetAvailabilityService.availableNotifier,
      builder: (context, timesheetAvailable, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        /// Option buttons
        if (_open) ...[
          /// "Timer Recording" starting a new timer while one is already
          /// running used to silently auto-stop-and-save the running one
          /// first -- offering it at all while a timer is active invited
          /// an accidental swap. Hidden here until the active timer is
          /// properly stopped/saved (via the timer card shown elsewhere),
          /// at which point this reappears for starting a fresh one.
          if (!isTimerRunning && timesheetAvailable) ...[
            _FabOption(
              label: 'Timer Recording',
              icon: HugeIcons.strokeRoundedPlay,
              isDark: isDark,
              loading: _isStarting,
              onTap: _onStartTimer,
            ),
            const SizedBox(height: 12),
          ],
          _FabOption(
            label: 'Create Task',
            icon: HugeIcons.strokeRoundedTaskAdd01,
            isDark: isDark,
            loading: false,
            onTap: () async {
              _close();
              final provider = context.read<TaskProvider>();
              final dashTaskProvider = context.read<DashboardTaskProvider>();
              final created = await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CreateTaskScreen()),
              );
              if (created == true && context.mounted) {
                provider.refresh();
                dashTaskProvider.refresh();
                context.read<TaskStatsProvider>().refresh();
              }
            },
          ),
          const SizedBox(height: 16),
        ],

        /// Main FAB
        FloatingActionButton(
          onPressed: _toggle,
          backgroundColor: primaryColor,
          foregroundColor: Colors.white,
          elevation: 4,
          child: const Icon(Icons.add_rounded, size: 28),
        ),
      ],
      ),
    );
  }
}

class _TimesheetFab extends StatefulWidget {
  const _TimesheetFab();

  @override
  State<_TimesheetFab> createState() => _TimesheetFabState();
}

class _TimesheetFabState extends State<_TimesheetFab> {
  bool _open = false;
  bool _isStarting = false;
  final _service = TimesheetService();

  @override
  void initState() {
    super.initState();
    TimesheetAvailabilityService.isAvailable();
  }

  Future<void> _toggle() async {
    // Both options below are hidden when Timesheets aren't available, so
    // expanding would otherwise show an empty menu with nothing to tap.
    // Re-checks fresh rather than trusting a possibly-stale cached `false`
    // -- this FAB is kept alive for the whole session, so tapping it is
    // also the user's most natural way to retry right after an
    // administrator fixes the server-side configuration.
    if (!TimesheetAvailabilityService.availableNotifier.value) {
      final available = await TimesheetAvailabilityService.isAvailable();
      if (!mounted) return;
      if (!available) {
        CustomSnackbar.showInfo(
          context,
          TimesheetAvailabilityService.unavailableMessage,
        );
        return;
      }
    }
    setState(() => _open = !_open);
  }

  void _close() => setState(() => _open = false);

  Future<void> _onStartTimer() async {
    _close();
    final task = await ProjectPickerSheet.show(context);
    if (task == null || !mounted) return;

    setState(() => _isStarting = true);

    final timerProv = context.read<TimesheetProvider>();

    // Another timer is running: ask whether to save or discard it first.
    if (!await TimerSwitch.resolve(context, timerProv, newTaskId: task.id)) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    final timesheetId = await _service.startTimer(task.id);
    if (!mounted) return;

    if (timesheetId == null) {
      setState(() => _isStarting = false);
      final message =
          TimesheetService.lastError ?? 'Could not start timer. Please try again.';
      if (TimesheetService.lastErrorIsInfo) {
        CustomSnackbar.showInfo(context, message);
      } else {
        CustomSnackbar.showError(context, message);
      }
      return;
    }

    timerProv.startGlobalTimer(task, timesheetId);
    final note = await TimesheetService.noTaskLinkNote();
    setState(() => _isStarting = false);
    if (mounted) {
      CustomSnackbar.showSuccess(
        context,
        note == null
            ? 'Timer started on "${task.name}"'
            : 'Timer started on "${task.name}". $note',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTimerRunning = context.watch<TimesheetProvider>().isTimerRunning;

    return ValueListenableBuilder<bool>(
      valueListenable: TimesheetAvailabilityService.availableNotifier,
      builder: (context, timesheetAvailable, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        /// Option buttons
        if (_open) ...[
          /// Hidden while a timer is already running -- see the matching
          /// comment in _DashboardFabState for why. Both options are also
          /// hidden outright when Timesheets aren't available on this
          /// server at all (module not installed / no Field Service
          /// project configured) -- there's nowhere to log a timer or a
          /// manual entry against in that case.
          if (!isTimerRunning && timesheetAvailable) ...[
            _FabOption(
              label: 'Timer Recording',
              icon: HugeIcons.strokeRoundedPlay,
              isDark: isDark,
              loading: _isStarting,
              onTap: _onStartTimer,
            ),
            const SizedBox(height: 12),
          ],
          if (timesheetAvailable) ...[
            _FabOption(
              label: 'Manual Recording',
              icon: HugeIcons.strokeRoundedNoteAdd,
              isDark: isDark,
              loading: false,
              onTap: () async {
                _close();
                final saved = await AddTimesheetScreen.push(context);
                if (saved && context.mounted) {
                  context.read<TimesheetListProvider>().refresh();
                }
              },
            ),
            const SizedBox(height: 16),
          ],
        ],

        /// Main FAB
        FloatingActionButton(
          onPressed: _toggle,
          backgroundColor: primaryColor,
          foregroundColor: Colors.white,
          elevation: 4,
          child: HugeIcon(
            icon: HugeIcons.strokeRoundedTimer01,
            color: Colors.white,
            size: 26,
          ),
        ),
      ],
      ),
    );
  }
}

class _FabOption extends StatelessWidget {
  final String label;
  final List<List<dynamic>> icon;
  final bool isDark;
  final bool loading;
  final VoidCallback onTap;

  const _FabOption({
    required this.label,
    required this.icon,
    required this.isDark,
    required this.loading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          /// Label pill
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? AppColors.elevatedDark : Colors.white,
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.1),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
          const SizedBox(width: 12),

          /// Mini FAB
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: primaryColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: primaryColor.withValues(alpha: 0.4),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Center(
              child: HugeIcon(icon: icon, color: Colors.white, size: 22),
            ),
          ),
        ],
      ),
    );
  }
}
