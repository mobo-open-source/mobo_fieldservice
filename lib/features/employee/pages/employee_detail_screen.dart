import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../model/employee_model.dart';
import '../model/employee_stats_model.dart';
import '../service/employee_stats_service.dart';
import '../widgets/detail/employee_contact_card.dart';
import '../widgets/detail/employee_detail_shimmer.dart';
import '../widgets/detail/employee_donut_chart.dart';
import '../widgets/detail/employee_hero_card.dart';
import '../widgets/detail/employee_hours_row.dart';
import '../widgets/detail/employee_stats_grid.dart';
import 'assignee_task_list_screen.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Detail screen for one assignee: hero and contact cards plus their field service overview.
///
/// Shows task counts (as a donut chart and tappable tiles that open the matching
/// task list) and logged hours for [assignee].
class EmployeeDetailScreen extends StatefulWidget {
  /// The assignee whose details are shown.
  final AssigneeModel assignee;
  const EmployeeDetailScreen({super.key, required this.assignee});

  @override
  State<EmployeeDetailScreen> createState() => _EmployeeDetailScreenState();
}

/// State for [EmployeeDetailScreen]; loads and refreshes the assignee's stats.
class _EmployeeDetailScreenState extends State<EmployeeDetailScreen> {
  /// Service that computes the assignee's task counts and hours.
  final _service = EmployeeStatsService();
  /// Latest loaded stats, or null before the first successful load.
  EmployeeStats? _stats;
  /// Whether the first load is in progress (shows the shimmer).
  bool _isLoading = true;

  /// The counts couldn't be read (no connection, ...): shown with a Retry
  /// instead of a shimmer that never ends or zeros that look real.
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }


  /// Loads the assignee's stats, showing the shimmer again when retrying after an error.
  Future<void> _loadStats() async {
    if (_error != null) {
      setState(() {
        _error = null;
        _isLoading = true;
      });
    }
    try {
      final stats = await _service.fetchStats(
        widget.assignee.id,
        resourceId: widget.assignee.resourceId,
        employeeId: widget.assignee.employeeId,
      );
      if (mounted) {
        setState(() {
          _stats = stats;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _isLoading = false;
        });
      }
    }
  }

  /// Pull-to-refresh: re-reads the stats, keeping what is on screen if the request fails.
  Future<void> _refresh() async {
    try {
      final stats = await _service.fetchStats(
        widget.assignee.id,
        resourceId: widget.assignee.resourceId,
        employeeId: widget.assignee.employeeId,
      );
      if (mounted) {
        setState(() {
          _stats = stats;
          _error = null;
        });
      }
    } catch (e) {
      // Keep what is on screen; with nothing yet, say why.
      if (mounted && _stats == null) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.cardDark : Colors.white;
    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.04),
      blurRadius: 10,
      offset: const Offset(0, 3),
    );

    return Scaffold(
      appBar: AppBar(
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        title: Text(
          'Assignees Details',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        systemOverlayStyle:
            isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: primaryColor,
          onRefresh: _refresh,
          child: _isLoading
              ? const EmployeeDetailShimmer()
              : (_error != null && _stats == null)
              ? CommonErrorWidget.forError(
                  title: 'Failed to Load Overview',
                  error: _error!,
                  onRetry: _loadStats,
                )
              : _Body(
                  assignee: widget.assignee,
                  stats: _stats ?? const EmployeeStats.empty(),
                  isDark: isDark,
                  cardBg: cardBg,
                  shadow: shadow,
                ),
        ),
      ),
    );
  }
}

/// Scrollable content of the detail screen once stats are available.
class _Body extends StatelessWidget {
  /// The assignee whose details are shown.
  final AssigneeModel assignee;
  /// The figures to display.
  final EmployeeStats stats;
  final bool isDark;
  /// Background colour shared by the cards.
  final Color cardBg;
  /// Shadow shared by the cards.
  final BoxShadow shadow;

  const _Body({
    required this.assignee,
    required this.stats,
    required this.isDark,
    required this.cardBg,
    required this.shadow,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          EmployeeHeroCard(
            assignee: assignee,
            isDark: isDark,
            cardBg: cardBg,
            shadow: shadow,
          ),
          const SizedBox(height: 16),
          EmployeeContactCard(
            assignee: assignee,
            isDark: isDark,
            cardBg: cardBg,
            shadow: shadow,
          ),
          const SizedBox(height: 20),
          Text(
            'Field Service Overview',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          EmployeeDonutChart(
            stats: stats,
            isDark: isDark,
            cardBg: cardBg,
            shadow: shadow,
          ),
          const SizedBox(height: 16),

          EmployeeStatsGrid(
            stats: stats,
            onTileTap: (bucket, title) {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AssigneeTaskListScreen(
                    userId: assignee.id,
                    resourceId: assignee.resourceId,
                    assigneeName: assignee.name,
                    bucket: bucket,
                    title: title,
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 12),
          EmployeeHoursRow(stats: stats),

        ],
      ),
    );
  }
}
