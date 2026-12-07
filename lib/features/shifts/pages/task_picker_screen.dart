import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../../shared/widgets/empty_state.dart';
import '../../../shared/widgets/errors/common_error_widget.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../../tasks/pages/create_task_screen.dart';
import '../model/shift_model.dart';
import '../services/shift_service.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../widgets/shift_widgets.dart';

/// The shift form's Task field (Odoo 20, `project_forecast`): the app's
/// version of Odoo's "Search: Task" dialog -- the project's tasks (every
/// task while no project is chosen), grouped by stage with folded stages
/// collapsed, plus "Create New", which opens the Create Task screen.
///
/// Pops with the chosen / created task as `{'id', 'name', 'project_id'}`.
class TaskPickerScreen extends StatefulWidget {
  /// Project whose tasks are listed; null lists tasks of every project.
  final int? projectId;
  /// Name of [projectId], shown under the title and used to pre-fill Create New.
  final String? projectName;
  /// Task currently chosen in the form, highlighted in the list.
  final int? selectedTaskId;

  const TaskPickerScreen({
    super.key,
    this.projectId,
    this.projectName,
    this.selectedTaskId,
  });

  @override
  State<TaskPickerScreen> createState() => _TaskPickerScreenState();
}

/// State for [TaskPickerScreen]; loads tasks, debounces search and tracks which
/// stage groups are open.
class _TaskPickerScreenState extends State<TaskPickerScreen> {
  /// Backend access for loading task choices.
  final _service = ShiftService();
  /// Controller of the search bar.
  final _searchCtrl = TextEditingController();
  /// Timer that delays search requests until typing pauses.
  Timer? _debounce;

  /// Last loaded tasks, grouped by stage; null before the first load.
  TaskChoices? _data;
  /// True while a load is in progress.
  bool _loading = true;
  /// Message of the last failed load, or null.
  String? _error;
  /// Incremented per load so a slower, older reply cannot overwrite a newer one.
  int _generation = 0;

  /// Stages the user opened / closed; folded stages start closed.
  final Set<int> _opened = {};
  final Set<int> _closed = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Fetches the tasks for the project and current search text, ignoring the reply
  /// if the screen is gone or a newer load started.
  Future<void> _load() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _service.fetchTaskChoices(
        projectId: widget.projectId,
        search: _searchCtrl.text,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  /// Reloads the list 350 ms after the user stops typing.
  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  /// Whether the stage group [stageId] is expanded: opened by the user, or not
  /// folded and not closed by the user.
  bool _isOpen(int stageId, bool folded) =>
      _opened.contains(stageId) || (!folded && !_closed.contains(stageId));

  /// Expands or collapses the stage group [stageId], remembering the user's choice
  /// over the folded default.
  void _toggle(int stageId, bool folded) {
    setState(() {
      if (_isOpen(stageId, folded)) {
        _opened.remove(stageId);
        _closed.add(stageId);
      } else {
        _closed.remove(stageId);
        _opened.add(stageId);
      }
    });
  }

  /// Opens the Create Task screen (pre-filled with the project) and, if a task
  /// was created, closes the picker returning it.
  Future<void> _createNew() async {
    final created = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => CreateTaskScreen(
          odoo20ProjectTask: true,
          initialProject: widget.projectId == null
              ? null
              : {'id': widget.projectId, 'name': widget.projectName ?? ''},
        ),
      ),
    );
    if (created != null && mounted) Navigator.pop(context, created);
  }

  /// Builds the app bar with the project name, search bar, task list and the
  /// Close / Create New footer.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: HugeIcon(
            icon: HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black87,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Select Task',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            Text(
              widget.projectName?.isNotEmpty == true
                  ? widget.projectName!
                  : 'All projects',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: MoboSearchBar(
              controller: _searchCtrl,
              hintText: 'Search tasks',
              onChanged: _onSearch,
            ),
          ),
          Expanded(child: _body(isDark)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(
                        color: AppColors.primary,
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.pop(context),
                    child: const Text(
                      'Close',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      elevation: 0,
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _createNew,
                    child: const Text(
                      'Create New',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Builds the list body: loader, error view, empty state, or the tasks grouped
  /// under collapsible stage headers (with an overlay loader while refreshing).
  Widget _body(bool isDark) {
    if (_loading && _data == null) {
      return const Center(
        child: MoboLoader(color: AppColors.primary),
      );
    }
    if (_error != null && _data == null) {
      return CommonErrorWidget(
        title: 'Failed to Load Tasks',
        message: _error!,
        onRetry: () {
              OdooSessionManager.recheckServer();
              _load();
            },
      );
    }
    final data = _data!;
    if (data.tasks.isEmpty) {
      final searching = _searchCtrl.text.trim().isNotEmpty;
      return EmptyState(
        icon: Icons.task_alt_rounded,
        title: 'No Tasks Found',
        subtitle: searching
            ? 'No task matches your search'
            : 'Tap "Create New" to add a task to this project',
      );
    }

    final groups = data.byStage;
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            for (final (stage, tasks) in groups) ...[
              _stageHeader(stage, tasks.length, data, isDark),
              if (_isOpen(
                stage?.id ?? -1,
                data.foldedStageIds.contains(stage?.id),
              ))
                for (final t in tasks) _taskRow(t, isDark),
            ],
          ],
        ),
        if (_loading)
          const Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: Center(
              child: MoboLoader(color: AppColors.primary, size: 28),
            ),
          ),
      ],
    );
  }

  /// Builds the tappable stage header with its name, record count and an
  /// expand/collapse arrow.
  Widget _stageHeader(
    ShiftRef? stage,
    int count,
    TaskChoices data,
    bool isDark,
  ) {
    final id = stage?.id ?? -1;
    final folded = data.foldedStageIds.contains(id);
    final open = _isOpen(id, folded);
    return InkWell(
      onTap: () => _toggle(id, folded),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(
              open
                  ? Icons.keyboard_arrow_down_rounded
                  : Icons.keyboard_arrow_right_rounded,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
            const SizedBox(width: 4),
            Text(
              stage?.name ?? 'No Stage',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              count == 1 ? '1 record' : '$count records',
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Builds one selectable task row (name, project and assignees, priority stars,
  /// selected check). Tapping pops the screen with the task.
  Widget _taskRow(TaskChoice t, bool isDark) {
    final selected = t.id == widget.selectedTaskId;
    final meta = [
      if (widget.projectId == null && t.project != null) t.project!.name,
      if (t.assignees.isNotEmpty) t.assignees.join(', '),
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => Navigator.pop(context, t.toResult()),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? AppColors.primary
                    : (isDark ? Colors.grey[800]! : Colors.grey[200]!),
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.name,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? AppColors.primary
                              : (isDark ? Colors.white : Colors.black87),
                        ),
                      ),
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? Colors.grey[400] : Colors.grey[600],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (t.priority > 0) ...[
                  const SizedBox(width: 8),
                  ShiftPriorityStars(
                    priority: t.priority,
                    isDark: isDark,
                    size: 15,
                    showEmpty: false,
                  ),
                ],
                if (selected) ...[
                  const SizedBox(width: 8),
                  const Icon(
                    Icons.check_rounded,
                    color: AppColors.primary,
                    size: 20,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
