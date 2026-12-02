import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../profile/providers/profile_provider.dart';
import '../provider/check_in_provider.dart';
import '../provider/task_stats_provider.dart';
import '../widget/check_in_widget.dart';
import '../widget/greeting_card_shimmer.dart';
import '../widget/greeting_card_widget.dart';
import '../widget/task_stats_grid.dart';
import '../widget/task_stats_shimmer.dart';
import '../provider/dashboard_task_provider.dart';
import '../widget/timer_widget.dart';
import '../widget/dashboard_task_tabs.dart';
import '../provider/timesheet_provider.dart';
import '../../../core/services/timesheet_availability_service.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Home tab showing the greeting card, check-in, running timer, task tabs and task statistics.
///
/// Pull-to-refresh reloads the check-in, statistics and task providers.
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

/// State for [DashboardScreen]; triggers the initial data load and the pull-to-refresh.
class _DashboardScreenState extends State<DashboardScreen> {
  /// Vertical gap between the dashboard's sections.
  static const double _sectionGap = 28;

  @override
  /// Loads all dashboard data after the first frame.
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  /// Initial load — called once on mount, refreshes all data for current user.
  Future<void> _loadAll() async {
    if (!mounted) return;
    await _onRefresh();
  }

  /// Pull-to-refresh — refreshes all data with shimmers.
  Future<void> _onRefresh() async {
    if (!mounted) return;
    await Future.wait([
      context.read<CheckInProvider>().refresh(),
      context.read<TaskStatsProvider>().refresh(),
      context.read<DashboardTaskProvider>().refresh(),
      // Timer / Manual recording follow a module installed meanwhile (the
      // providers above have just made the app ask the server again).
      TimesheetAvailabilityService.isAvailable(),
    ]);
  }

  @override
  /// Builds the scrollable dashboard.
  ///
  /// The timer widget is placed after the check-in card while a timer is running and
  /// at the bottom otherwise. Shimmers replace the greeting card and statistics while
  /// the profile is loading.
  Widget build(BuildContext context) {
    final profileProvider = context.watch<ProfileProvider>();
    final isProfileLoading =
        profileProvider.isLoading && profileProvider.userData == null;
    final isTimerRunning = context.watch<TimesheetProvider>().isTimerRunning;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _onRefresh,
        color: AppColors.primary,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Extra bottom padding so the last card scrolls clear of the
          // floating action button (56px button + 16px margin + breathing room).
          padding: const EdgeInsets.fromLTRB(15, 15, 15, 88),
          child: Column(
            children: [
              // Greeting card
              isProfileLoading
                  ? const GreetingCardShimmer()
                  : GreetingCardWidget(profileProvider: profileProvider),
              const SizedBox(height: _sectionGap),

              // Check-in widget
              const CheckInWidget(),

              // Timer widget
              if (isTimerRunning) ...[
                const SizedBox(height: _sectionGap),

                const TimerWidget(),
              ],

              const SizedBox(height: _sectionGap),

              // Dashboard tasks
              const DashboardTaskTabs(),
              // DashboardTaskTabs already ends with its own 16px.
              const SizedBox(height: _sectionGap - 16),

              // Task stats
              isProfileLoading
                  ? const TaskStatsShimmer()
                  : const TaskStatsGrid(),
              const SizedBox(height: _sectionGap),

              // Timer widget
              if (!isTimerRunning) ...[
                const TimerWidget(),
                const SizedBox(height: 20),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
