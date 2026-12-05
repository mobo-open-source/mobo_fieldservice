import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../tasks/model/task_model.dart';
import '../../tasks/services/task_service.dart';
import '../../tasks/widgets/task_card.dart';

/// Opened by tapping one of the "Field Service Overview" tiles on the
/// Assignee detail screen (Active / Completed / Assigned / Cancelled).
/// Fetches the exact task list behind that tile's count for [userId], using
/// the same domain per bucket as [EmployeeStatsService.fetchStats] so the
/// list always matches the number the user tapped.
class AssigneeTaskListScreen extends StatefulWidget {
  /// Id of the assigned user (or pseudo-assignee) whose tasks are listed.
  final int userId;

  /// Odoo 20: the Planning resource whose visits to list (see AssigneeModel).
  final int? resourceId;
  /// Name shown under the title.
  final String assigneeName;
  /// Which group of tasks (active, completed, ...) to list.
  final AssigneeTaskBucket bucket;
  /// Screen title, matching the tile that was tapped.
  final String title;

  const AssigneeTaskListScreen({
    super.key,
    required this.userId,
    this.resourceId,
    required this.assigneeName,
    required this.bucket,
    required this.title,
  });

  @override
  State<AssigneeTaskListScreen> createState() =>
      _AssigneeTaskListScreenState();
}

/// State for [AssigneeTaskListScreen]; loads the tasks and handles refresh and errors.
class _AssigneeTaskListScreenState extends State<AssigneeTaskListScreen> {
  /// Service used to fetch the assignee's tasks.
  final _service = TaskService();
  /// Loaded tasks, or null before the first successful load.
  List<TaskModel>? _tasks;
  /// Whether a load is in progress.
  bool _isLoading = true;
  /// Whether the last load failed.
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Loads (or reloads) the assignee's tasks for the chosen bucket, tracking loading and error state.
  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _hasError = false;
    });
    try {
      final tasks = await _service.fetchTasksForAssignee(
        userId: widget.userId,
        resourceId: widget.resourceId,
        bucket: widget.bucket,
      );
      if (!mounted) return;
      setState(() {
        _tasks = tasks;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasError = true;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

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
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
            Text(
              widget.assigneeName,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white60 : Colors.black54,
              ),
            ),
          ],
        ),
        systemOverlayStyle:
            isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          color: primaryColor,
          onRefresh: _load,
          child: _buildBody(isDark),
        ),
      ),
    );
  }

  /// Builds the body for the current state: loader, error with retry, empty state or the task cards.
  Widget _buildBody(bool isDark) {
    if (_isLoading) {
      return const Center(child: MoboLoader(color: primaryColor));
    }

    if (_hasError) {
      return CommonErrorWidget(
        title: 'Failed to Load Tasks',
        message: 'Something went wrong while loading tasks.',
        onRetry: _load,
      );
    }

    final tasks = _tasks ?? const [];
    if (tasks.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: EmptyState(
              lottieAsset: 'assets/lotties/empty ghost.json',
              title: 'No Tasks Found',
              subtitle: 'No tasks in "${widget.title}" for ${widget.assigneeName}.',
            ),
          ),
        ],
      );
    }

    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: tasks.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TaskCard(task: tasks[index], isDark: isDark),
      ),
    );
  }
}
