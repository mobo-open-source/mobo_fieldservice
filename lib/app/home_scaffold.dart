import '../shared/widgets/avatars/profile_avatar.dart';
import 'package:mobo_feild_service/shared/helper/timer_switch.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:shimmer/shimmer.dart';
import 'package:provider/provider.dart';

import '../core/const/app_colors.dart';
import '../core/services/odoo_session_manager.dart';
import '../core/services/biometric_context_service.dart';
import '../core/services/biometric_service.dart';
import '../features/login/pages/app_lock_screen.dart';
import '../features/login/pages/server_setup_screen.dart';
import '../core/services/connectivity_service.dart';
import '../core/services/timer_notification_service.dart';
import '../shared/widgets/timer/running_timer_bar.dart';
import '../features/tasks/pages/task_detail_screen.dart';
import '../features/tasks/services/task_service.dart';
import '../core/services/database_expiry_service.dart';
import '../core/services/timesheet_availability_service.dart';
import '../shared/widgets/dialogs/access_denied_dialog.dart';
import '../shared/widgets/dialogs/app_update_alert.dart';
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
import '../core/services/fsm_gateway.dart';
import '../features/shifts/pages/shift_form_screen.dart';
import '../features/shifts/provider/shift_list_provider.dart';
import '../core/services/planning_fsm_service.dart';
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

/// Main shell of the signed-in app.
///
/// Hosts the five bottom-navigation tabs (Dashboard, Task/Shift, Assignees, Map,
/// Timesheets) in one kept-alive stack, together with the app bar, the per-tab
/// floating buttons and the running-timer chip.
class HomeScaffold extends StatefulWidget {
  const HomeScaffold({super.key});
  @override
  State<HomeScaffold> createState() => _HomeScaffoldState();
}

/// State for [HomeScaffold]; wires up lifecycle, timer-notification and tab-refresh handling.
class _HomeScaffoldState extends State<HomeScaffold>
    with WidgetsBindingObserver {
  /// Bumped when the avatar swaps between loading, photo and placeholder,
  /// so a quick photo → loading → photo swap (a session ending resets the
  /// profile) never gives the fading-out and incoming avatar the same key
  /// ("Duplicate keys found" in the AnimatedSwitcher).
  int _avatarSwaps = 0;
  String? _avatarShape;

  /// Whether the current session belongs to a stock user, refreshed on each resume.
  bool _isStockUser = false;

  /// How long the app may stay in the background before App Lock asks again.
  /// Short trips (a phone call, the navigation app) don't re-lock.
  static const Duration _relockAfter = Duration(seconds: 30);

  /// When the app last left the foreground, or null while it is in front.
  DateTime? _backgroundedAt;

  /// Whether the App Lock screen is currently shown over the app.
  bool _lockShowing = false;

  /// Registers lifecycle and timer-notification listeners, starts connectivity monitoring and
  /// kicks off the initial profile, company and review-prompt loads after the first frame.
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


    // Start connectivity/internet monitoring and seed current server URL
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

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tabs = context.read<MapProvider>()..addListener(_onHomeTabChanged);
      _shownTab = _tabs!.activeHomeTab;
    });

    // Ensure ProfileProvider fetches user data on app start
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        context.read<CompanyProvider>().initialize();

        // Show the last-known cached name/avatar instantly (e.g. after an
        // app restart) instead of the greeting card/appbar sitting on the
        // placeholder icon until the network round-trip below completes.
        final profileProvider = context.read<ProfileProvider>();
        await profileProvider.loadCachedUser();
        if (mounted) profileProvider.fetchUserProfile();
      }
    });
  }

  /// Provider that holds the active bottom-nav tab, observed to refresh tabs when they are shown.
  MapProvider? _tabs;
  /// Tab index last handled by [_onHomeTabChanged], used to ignore repeat notifications.
  int? _shownTab;

  /// Every tab is built once and kept alive in the IndexedStack, so what it
  /// showed on first mount would stay forever: it re-reads its data quietly
  /// (screen stays as is) each time it is shown again. This used to run
  /// only from a bottom-nav tap, so coming back to the Dashboard with the
  /// back gesture -- e.g. after a Task Overview tile opened the Task tab --
  /// kept its old counts next to a list that had just been read. The Task
  /// tab (1) re-fetches on arrival itself, with its filters (re)applied.
  void _onHomeTabChanged() {
    final tab = _tabs?.activeHomeTab;
    if (tab == null || tab == _shownTab) return;
    _shownTab = tab;
    if (tab != 1) _refreshTab(tab);
  }

  @override
  void dispose() {
    _tabs?.removeListener(_onHomeTabChanged);
    TimerNotificationService.instance.pendingIntent.removeListener(
      _onTimerNotification,
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Tapping the running-timer chip opens that task (same route as tapping
  /// the timer notification).
  void _openRunningTask(int taskId) {
    TimerNotificationService.instance.pendingIntent.value =
        TimerNotificationIntent(taskId, 'open');
  }

  /// [pages] with the running-timer chip floating 12px above their bottom
  /// edge (the bottom nav in portrait), centred so it clears the FAB. Hidden
  /// by the chip itself while no timer runs.
  Widget _withTimerChip(Widget pages) => Stack(
    fit: StackFit.expand,
    children: [
      pages,
      Positioned(
        left: 0,
        right: 0,
        bottom: 12,
        child: Center(child: RunningTimerBar(onOpen: _openRunningTask)),
      ),
    ],
  );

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

  /// Shows the App Lock screen over the app when App Lock is on, unless an
  /// account operation (login, account switch) is in progress. The screen
  /// can't be dismissed except by authenticating.
  Future<void> _relockIfEnabled() async {
    if (_lockShowing || !mounted) return;
    if (BiometricContextService().shouldSkipBiometric) return;
    if (!await BiometricService.isBiometricEnabled()) return;
    if (!mounted || _lockShowing) return;

    _lockShowing = true;
    try {
      await Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: const Duration(milliseconds: 200),
          pageBuilder: (lockContext, _, _) => PopScope(
            canPop: false,
            child: AppLockScreen(
              onAuthenticationSuccess: () => Navigator.of(lockContext).pop(),
            ),
          ),
        ),
      );
    } finally {
      _lockShowing = false;
    }
  }

  /// Reacts to the app being backgrounded or foregrounded.
  ///
  /// On `paused` it drops any text focus so a hidden field cannot reclaim the keyboard later.
  /// On `resumed` it re-validates the session, re-checks the server's modules, and refreshes the
  /// profile, task stats, timesheet availability and the tab currently on screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // App Lock used to be checked only at a cold start, so an app left in
    // the background stayed open. Remember when it was left, and ask again
    // on return after [_relockAfter].
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final leftAt = _backgroundedAt;
      _backgroundedAt = null;
      if (leftAt != null &&
          DateTime.now().difference(leftAt) >= _relockAfter) {
        _relockIfEnabled();
      }
    }
    // Only when really backgrounded (`paused`), and only while this screen
    // is the visible route. `inactive` also fires for transient things like
    // the keyboard/autofill popup, and this scaffold stays alive underneath
    // screens pushed on top of it (e.g. Add Account) -- so it used to drop
    // focus from *their* text field the moment the keyboard opened.
    if (state == AppLifecycleState.paused &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      // The bottom-nav tabs are kept alive in an IndexedStack, so a search
      // field focused on a background tab (Task/Assignees/Map) would still
      // hold IME focus when the app is backgrounded — reattaching the
      // keyboard on resume even though the visible tab is Dashboard. Drop
      // focus before backgrounding so no hidden field can reclaim it later.
      FocusManager.instance.primaryFocus?.unfocus();
    }
    if (state == AppLifecycleState.resumed) {
      _validateSession();

      // Coming back from the Odoo web client, where a module may just have
      // been installed: what the server has is asked again (see
      // OdooSessionManager.recheckServer), so the refreshes below see it.
      OdooSessionManager.recheckServer();

      // Refresh profile data (including avatar) when app resumes
      if (mounted) {
        context.read<ProfileProvider>().fetchUserProfile(forceRefresh: true);

        // A transient RPC hiccup on the very first load leaves this
        // uninitialized (see TaskStatsService._count) instead of stuck on
        // wrong zeros -- retry here so backgrounding and foregrounding the
        // app (common right after a fresh login) self-heals it instead of
        // requiring a manual pull-to-refresh.
        final taskStats = context.read<TaskStatsProvider>();
        if (!taskStats.isInitialized) {
          taskStats.fetch();
        }

        // Same self-heal, for the Timer/Manual Recording options — see
        // TimesheetAvailabilityService for why a negative result is never
        // cached, and its `availableNotifier` for how this one recheck
        // reaches every FAB/card that's been kept alive the whole time.
        TimesheetAvailabilityService.isAvailable();

        // Coming back from the Odoo web client (or another device): pick up
        // whatever changed meanwhile on the tab the user is looking at.
        // The other tabs refresh themselves when selected, so don't spend
        // a request on one nobody can see.
        _refreshTab(context.read<MapProvider>().activeHomeTab);
      }
    }
  }

  /// Quietly re-reads what bottom-nav tab [index] shows.
  ///
  /// All five tabs live in one IndexedStack and their providers outlive the
  /// session, so each used to load once on first mount and then only on
  /// pull-to-refresh or an in-app action -- anything changed on the Odoo side
  /// (web client, another device) stayed invisible until the app's data was
  /// cleared. Every call here is a no-op until that tab's first load has
  /// finished, keeps what's on screen (no shimmer), leaves it alone if the
  /// request fails, and is debounced, so calling it on every tab switch and
  /// app resume is cheap.
  void _refreshTab(int index) {
    if (!mounted) return;
    switch (index) {
      case 0:
        context.read<TaskStatsProvider>().refreshIfStale();
        context.read<DashboardTaskProvider>().refreshIfStale();
        context.read<CheckInProvider>().refreshIfStale();
      case 1:
        // Odoo 20: the tab lists shifts.
        if (FsmGateway.isPlanningCached) {
          context.read<ShiftListProvider>().refreshIfStale();
        } else {
          context.read<TaskProvider>().refreshIfStale();
        }
      case 2:
        context.read<AssigneeProvider>().refreshIfStale();
      case 3:
        context.read<MapProvider>().refreshIfStale();
      case 4:
        context.read<TimesheetListProvider>().refreshIfStale();
    }
  }

  /// Checks on resume that the session is still usable and signs the user out otherwise.
  ///
  /// Redirects to Server Setup when the session is invalid or the database has expired, logs out
  /// with an explanatory dialog when access was revoked, and otherwise refreshes [_isStockUser].
  /// Errors are swallowed so a transient failure never interrupts the user.
  Future<void> _validateSession() async {
    try {
      if (!mounted) return;
      final isValid = await OdooSessionManager.isSessionValid();
      if (!mounted) return;
      if (!isValid) {
        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(context, const ServerSetupScreen()),
          (route) => false,
        );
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
        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(
            context,
            const ServerSetupScreen(
              initialErrorMessage: DatabaseExpiredException.message,
            ),
          ),
          (route) => false,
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
        Navigator.of(context).pushAndRemoveUntil(
          dynamicRoute(context, const ServerSetupScreen()),
          (route) => false,
        );
        return;
      }

      if (mounted) {
        // Refresh permission check on resume
        final session = await OdooSessionManager.getCurrentSession();
        if (session != null && session.isStockUser != _isStockUser) {
          setState(() {
            _isStockUser = session.isStockUser;
          });
        }
      }
    } catch (e) {}
  }

  /// App bar titles of the bottom-nav tabs, in tab order.
  static const List<String> _titles = [
    'Dashboard',
    'Task',
    'Assignees',
    'Map',
    'Timesheets',
  ];

  /// Root screens of the bottom-nav tabs, in the same order as [_titles].
  final List<Widget> _screens = const [
    DashboardScreen(),
    TaskListScreen(),
    AssigneeListScreen(),
    MapScreen(),
    Homescreen(),
  ];

  /// Builds the scaffold and makes the system back gesture return to the Dashboard tab
  /// before exiting the app.
  @override
  Widget build(BuildContext context) {
    // CompanyProvider is now provided globally in main.dart
    //
    // Switching bottom-nav tabs (e.g. tapping a Task Overview count card,
    // which jumps straight to the Task tab) never pushes a route — it's
    // all one IndexedStack — so there was nothing on the Navigator stack
    // for the system back gesture to pop once you'd arrived that way,
    // and it fell through to closing the app instead. Back now returns to
    // the Dashboard tab first, like every other bottom-nav app, and only
    // behaves like a normal back (exits) once already on Dashboard.
    final activeHomeTab = context.watch<MapProvider>().activeHomeTab;
    // The update check sits on this screen: it is reached only after sign-in
    // and the app lock, so the dialog never covers either.
    return AppUpdateAlert(
      child: PopScope(
        canPop: activeHomeTab == 0,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) return;
          context.read<MapProvider>().setActiveHomeTab(0);
        },
        child: Scaffold(body: _buildScreenWithAppBar(Container())),
      ),
    );
  }

  /// Builds the app bar, the tab stack, the floating button for the active tab and the
  /// navigation (bottom bar in portrait, side rail in landscape).
  ///
  /// The [screen] argument is not used. Selecting the Task tab through its own icon resets
  /// its filters to the default "mine" view.
  Widget _buildScreenWithAppBar(Widget screen) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Consumer<MapProvider>(
      builder: (context, mapProvider, _) {
        final activeIndex = mapProvider.activeHomeTab;
        final isLandscape =
            MediaQuery.of(context).orientation == Orientation.landscape;

        void onTabSelected(int i) {
          FocusManager.instance.primaryFocus?.unfocus();

          // TaskProvider is one shared instance for the whole app,
          // so a filter a dashboard tile applied (e.g. tapping
          // "Completed" sets {myTasks, closedTasks} before
          // switching tabs) stays selected indefinitely -- even
          // after leaving and coming back to this tab later via
          // its own bottom-nav icon. That's what made the task
          // list look like it "didn't match" the dashboard's
          // counts even once the counts and domains themselves
          // were already correct: the list was still silently
          // filtered down to whatever an earlier tile tap left
          // behind. Arriving at the Task tab through its own icon
          // (as opposed to a tile's deliberate, just-applied
          // filter) should always land on the same default view
          // as the "Assigned" tile. Guarded on an actual tab
          // change so re-tapping the already-open Task tab never
          // clobbers filters picked from its own filter sheet.
          if (i == 1 && i != activeIndex) {
            if (FsmGateway.isPlanningCached) {
              // Odoo 20: the same default for the Shifts list.
              final shifts = context.read<ShiftListProvider>();
              shifts.applyFilters(
                mine: true,
                states: const {},
                groupBy: shifts.groupBy,
              );
            } else {
              context.read<TaskProvider>().setFilters({
                TaskFilterBy.myTasks,
              });
            }
          }

          // The tab re-reads its data quietly when it is shown (see
          // _onHomeTabChanged), whichever way it was reached.
          mapProvider.setActiveHomeTab(i);
        }

        final pages = IndexedStack(index: activeIndex, children: _screens);

        return Scaffold(
          appBar: AppBar(
            elevation: 0,
            automaticallyImplyLeading: false,
            // Odoo 20: the Task tab is "Shift" (follows detection, which
            // can finish after this bar is first built).
            title: ValueListenableBuilder<bool>(
              valueListenable: FsmGateway.planningNotifier,
              builder: (context, planning, _) => Text(
                activeIndex == 1 && planning ? 'Shift' : _titles[activeIndex],
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
            ),
            actions: _buildProfileActions(context),
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            foregroundColor: Theme.of(context).primaryColor,
            centerTitle: false,
            surfaceTintColor: Colors.transparent,
          ),

          // Landscape moves the tab bar to a rail on the left (same move
          // most apps make — GitHub's included — once rotating gives up
          // height but gains width a bottom strip can't use) instead of
          // leaving the bottom bar squeezed under a now-short, wide
          // screen. Portrait is untouched below.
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
                          Expanded(child: _withTimerChip(pages)),
                        ],
                      ),
                    ),
                  ],
                ))
              : _withTimerChip(pages),
          floatingActionButton: activeIndex == 0
              ? const _DashboardFab()
              : activeIndex == 1
              ? FloatingActionButton(
                  onPressed: () async {
                    // Odoo 20: the tab lists shifts -- create a shift.
                    if (FsmGateway.isPlanningCached) {
                      await _createShift(context);
                      return;
                    }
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

  /// Builds the app bar actions: the company selector and the profile avatar button.
  ///
  /// Switching company resets and reloads every per-company data source and cache.
  List<Widget> _buildProfileActions(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return [
      // Company selector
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
          final shifts = context.read<ShiftListProvider>();

          // Per-company caches: the company's Field Service project (Odoo
          // 20 timesheets are booked on it) and whether timesheets are
          // available there.
          PlanningFsmService.reset();
          TimesheetAvailabilityService.reset();

          // Clear stale data immediately — shimmer shows while fresh data loads
          checkIn.reset();
          taskStats.reset();
          dashTasks.reset();
          tasks.reset();
          employees.reset();
          timesheetList.reset();
          mapProv.resetTab();

          // Reload all data sources for the new company/account.
          // tasks/employees/timesheetList reset() triggers their screen listeners
          // to auto-call init()/fetchAssignees()/init() from Odoo.
          mapProv.refresh();
          unawaited(
            Future.wait([
              checkIn.init(),
              taskStats.fetch(),
              dashTasks.refresh(),
              // Odoo 20: the Shift tab lists the new company's shifts.
              shifts.reloadForCompany(),
              TimesheetAvailabilityService.isAvailable(),

              // `res.users.employee_id` is computed per active company
              // (`hr.employee` search filters on `company_id = env.company`),
              // so job_title/work_phone/private address all belong to
              // whichever `hr.employee` the OLD company resolved to. Without
              // this refresh, ProfileProvider keeps serving that stale
              // employee_id after the switch, and an edit made afterwards
              // would write straight into the previous company's employee
              // record instead of the one now active.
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
            final avatarShape = '$isLoading/${userAvatar != null}';
            if (_avatarShape != null && _avatarShape != avatarShape) {
              _avatarSwaps++;
            }
            _avatarShape = avatarShape;

            return IconButton(
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: isLoading
                    ? SizedBox(
                        key: ValueKey('avatar_loading_$_avatarSwaps'),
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
                        key: ValueKey('avatar_ready_$_avatarSwaps'),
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

/// Expandable floating button of the Dashboard tab.
///
/// Offers starting a timer (when none is running and timesheets are available) and creating
/// a task, or a shift on Odoo 20.
class _DashboardFab extends StatefulWidget {
  const _DashboardFab();

  @override
  State<_DashboardFab> createState() => _DashboardFabState();
}

/// State for [_DashboardFab].
class _DashboardFabState extends State<_DashboardFab> {
  /// Whether the option menu above the main button is expanded.
  bool _open = false;
  /// Whether a timer is currently being started, shown as a loading state on the option.
  bool _isStarting = false;
  /// Service used to start the timer on the server.
  final _service = TimesheetService();

  /// Warms the timesheet-availability cache so the options render correctly.
  @override
  void initState() {
    super.initState();
    TimesheetAvailabilityService.isAvailable();
  }

  /// Expands or collapses the option menu.
  void _toggle() => setState(() => _open = !_open);
  /// Collapses the option menu.
  void _close() => setState(() => _open = false);

  /// Lets the user pick a project/task or shift, resolves any timer already running, then starts
  /// a new timer on the server and registers it as the global timer.
  ///
  /// Shows an error or info snackbar when the server refuses to start it.
  Future<void> _onStartTimer() async {
    _close();
    final task = await ProjectPickerSheet.show(context);
    if (task == null || !mounted) return;

    setState(() => _isStarting = true);

    final timerProv = context.read<TimesheetProvider>();

    // Another timer is running: ask whether to save or discard it first.
    if (!await TimerSwitch.resolve(
      context,
      timerProv,
      newTaskId: task.id,
      newIsShift: task.isShift,
    )) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    // Odoo 20: the picked item is a shift (with or without a task); else a
    // task.
    final timesheetId = await _service.startTimerOn(task);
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
    // Only a shift's line may miss its link (server without the bridge).
    final note = task.isShift ? await TimesheetService.noTaskLinkNote() : null;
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

  /// Builds the main button and, when expanded, its option buttons.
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
        // Option buttons
        if (_open) ...[
          // "Timer Recording" starting a new timer while one is already
          // running used to silently auto-stop-and-save the running one
          // first -- offering it at all while a timer is active invited
          // an accidental swap. Hidden here until the active timer is
          // properly stopped/saved (via the timer card shown elsewhere),
          // at which point this reappears for starting a fresh one.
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
            label: FsmGateway.isPlanningCached ? 'Create Shift' : 'Create Task',
            icon: HugeIcons.strokeRoundedTaskAdd01,
            isDark: isDark,
            loading: false,
            onTap: () async {
              _close();
              // Odoo 20: a visit is a shift.
              if (FsmGateway.isPlanningCached) {
                await _createShift(context);
                return;
              }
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

        // Main FAB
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

/// Expandable floating button of the Timesheets tab.
///
/// Offers timer recording (when none is running) and manual recording, and is hidden entirely
/// when timesheets are not available on the server.
class _TimesheetFab extends StatefulWidget {
  const _TimesheetFab();

  @override
  State<_TimesheetFab> createState() => _TimesheetFabState();
}

/// State for [_TimesheetFab].
class _TimesheetFabState extends State<_TimesheetFab> {
  /// Whether the option menu above the main button is expanded.
  bool _open = false;
  /// Whether a timer is currently being started, shown as a loading state on the option.
  bool _isStarting = false;
  /// Service used to start the timer on the server.
  final _service = TimesheetService();

  /// Warms the timesheet-availability cache so the button renders correctly.
  @override
  void initState() {
    super.initState();
    TimesheetAvailabilityService.isAvailable();
  }

  /// Expands or collapses the option menu.
  ///
  /// When timesheets are flagged unavailable it re-checks the server first, so tapping the button
  /// is also a way to retry after an administrator fixes the configuration, and shows an info
  /// snackbar instead of opening an empty menu.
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

  /// Collapses the option menu.
  void _close() => setState(() => _open = false);

  /// Same flow as the Dashboard button: picks a project/task or shift, resolves any running timer
  /// and starts a new one on the server.
  Future<void> _onStartTimer() async {
    _close();
    final task = await ProjectPickerSheet.show(context);
    if (task == null || !mounted) return;

    setState(() => _isStarting = true);

    final timerProv = context.read<TimesheetProvider>();

    // Another timer is running: ask whether to save or discard it first.
    if (!await TimerSwitch.resolve(
      context,
      timerProv,
      newTaskId: task.id,
      newIsShift: task.isShift,
    )) {
      if (mounted) setState(() => _isStarting = false);
      return;
    }
    if (!mounted) return;

    // Odoo 20: the picked item is a shift (with or without a task); else a
    // task.
    final timesheetId = await _service.startTimerOn(task);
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
    // Only a shift's line may miss its link (server without the bridge).
    final note = task.isShift ? await TimesheetService.noTaskLinkNote() : null;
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

  /// Builds the main button and, when expanded, the timer and manual recording options.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTimerRunning = context.watch<TimesheetProvider>().isTimerRunning;

    return ValueListenableBuilder<bool>(
      valueListenable: TimesheetAvailabilityService.availableNotifier,
      builder: (context, timesheetAvailable, _) => !timesheetAvailable
          // Timesheets aren't available on this server (module not installed
          // / no Field Service project): there is nothing to record, so no
          // floating button at all. The list screen explains why.
          ? const SizedBox.shrink()
          : Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // Option buttons
        if (_open) ...[
          // Hidden while a timer is already running -- see the matching
          // comment in _DashboardFabState for why. Both options are also
          // hidden outright when Timesheets aren't available on this
          // server at all (module not installed / no Field Service
          // project configured) -- there's nowhere to log a timer or a
          // manual entry against in that case.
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

        // Main FAB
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

/// One labelled mini button in an expanded floating-button menu.
class _FabOption extends StatelessWidget {
  /// Text shown in the pill beside the button.
  final String label;
  /// HugeIcons icon data shown inside the round button.
  final List<List<dynamic>> icon;
  /// Whether to use the dark-theme label colors.
  final bool isDark;
  /// When true the option ignores taps while its action is in progress.
  final bool loading;
  /// Called when the option is tapped.
  final VoidCallback onTap;

  const _FabOption({
    required this.label,
    required this.icon,
    required this.isDark,
    required this.loading,
    required this.onTap,
  });

  /// Builds the label pill followed by the round icon button.
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Label pill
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

          // Mini FAB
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

/// Odoo 20: opens the shift form and, once saved, reloads everything that
/// shows shifts (the Shifts list, the dashboard tiles and task tabs).
Future<void> _createShift(BuildContext context) async {
  final shifts = context.read<ShiftListProvider>();
  final stats = context.read<TaskStatsProvider>();
  final dashboard = context.read<DashboardTaskProvider>();
  final created = await Navigator.push<bool>(
    context,
    MaterialPageRoute(builder: (_) => const ShiftFormScreen()),
  );
  if (created == true) {
    shifts.refresh();
    stats.refresh();
    dashboard.refresh();
  }
}
