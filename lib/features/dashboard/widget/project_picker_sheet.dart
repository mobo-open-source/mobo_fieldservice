import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:provider/provider.dart';

import '../../../core/exceptions/odoo_error_mapper.dart';
import '../../../core/services/fsm_gateway.dart';
import '../../../core/services/odoo_session_manager.dart';
import '../../../shared/widgets/search/mobo_search_bar.dart';
import '../model/project_item_model.dart';
import '../provider/timesheet_provider.dart';

/// Bottom sheet for choosing the task (Odoo 17-19) or shift (Odoo 20) to start the timer on.
///
/// Lists the items held by [TimesheetProvider] with a live search box and pops
/// with the chosen [ProjectItem].
class ProjectPickerSheet extends StatefulWidget {
  const ProjectPickerSheet({super.key});

  /// Opens the sheet and returns the picked item, or null if dismissed.
  ///
  /// Clears any previous search first so the list matches the (empty) search box.
  static Future<ProjectItem?> show(BuildContext context) {
    final provider = Provider.of<TimesheetProvider>(context, listen: false);
    // The search lives in the app-wide provider but the box starts empty on
    // every opening, so a search left from last time (the sheet closed by
    // picking a task, or the X) used to keep filtering the list behind an
    // empty box -- the same task kept showing, even after a refresh, until
    // something else was searched.
    provider.setQuery('');
    return showModalBottomSheet<ProjectItem>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ChangeNotifierProvider.value(
        value: provider,
        child: const ProjectPickerSheet(),
      ),
    );
  }

  @override
  State<ProjectPickerSheet> createState() => _ProjectPickerSheetState();
}

/// State for [ProjectPickerSheet]; owns the search controller and triggers the initial fetch.
class _ProjectPickerSheetState extends State<ProjectPickerSheet> {
  /// Controller of the search box; edits are forwarded to the provider's filter.
  final _searchCtrl = TextEditingController();
  /// The shared timesheet provider, captured once in [initState].
  late final TimesheetProvider _provider;

  @override
  void initState() {
    super.initState();
    _provider = context.read<TimesheetProvider>();
    // Filter on every edit of the box -- typing, deleting back to nothing or
    // the clear button. The list is already loaded, so there is nothing to
    // wait for; the search bar's own 450 ms debounce made a deleted search
    // linger, and was dropped altogether when the sheet closed first.
    _searchCtrl.addListener(_onSearchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _provider.fetchTasks();
    });
  }

  /// Applies the trimmed search text to the provider's filter.
  void _onSearchChanged() => _provider.setQuery(_searchCtrl.text.trim());

  @override
  void dispose() {
    _searchCtrl.removeListener(_onSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Odoo 20 lists the user's shifts that have a task.
    final shifts = FsmGateway.isPlanningCached;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      decoration: BoxDecoration(
        color: isDark ? AppColors.cardDark : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.black12,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shifts ? 'Select Shift' : 'Select Task',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        shifts
                            ? 'Choose a shift to start the timer'
                            : 'Choose a task to start the timer',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? Colors.grey[400] : Colors.grey[500],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    Icons.close,
                    color: isDark ? Colors.white54 : Colors.black45,
                  ),
                ),
              ],
            ),
          ),

          // Search bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: MoboSearchBar(
              controller: _searchCtrl,
              hintText: shifts ? 'Search shifts...' : 'Search tasks...',
              showBorder: true,
              // No onChanged: the controller listener above filters.
            ),
          ),
          Divider(
            height: 16,
            color: isDark ? Colors.grey[800] : AppColors.dividerLight,
          ),

          // List
          Flexible(child: _TaskList(isDark: isDark, shifts: shifts)),
        ],
      )),
    );
  }
}

// ─── Task list

/// Scrollable list of pickable items, with loading, error (with retry) and empty states.
class _TaskList extends StatelessWidget {
  final bool isDark;

  /// Odoo 20: the rows are shifts (named by their task).
  final bool shifts;
  const _TaskList({required this.isDark, required this.shifts});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<TimesheetProvider>();

    if (p.isLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: MoboLoader(color: primaryColor),
        ),
      );
    }

    if (p.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              OdooErrorMapper.isModuleMessage(p.error!)
                  ? 'Module Not Installed'
                  : (shifts ? 'Failed to load shifts' : 'Failed to load tasks'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              p.error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.grey[400] : Colors.grey.shade600,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 20),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: primaryColor,
                side: const BorderSide(color: primaryColor, width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 12,
                ),
              ),
              onPressed: () {
                // A module may have been installed meanwhile (e.g. Project
                // Planning, which gives shifts a task).
                OdooSessionManager.recheckServer();
                context.read<TimesheetProvider>().fetchTasks();
              },
              child: const Text(
                'Retry',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }

    final items = p.filtered;

    if (items.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: Center(
          child: Text(
            p.query.isEmpty
                ? (shifts
                      ? 'No shifts assigned to you'
                      : 'No field service tasks assigned to you')
                : 'No ${shifts ? 'shifts' : 'tasks'} match "${p.query}"',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade500, fontSize: 14),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (ctx, i) => _TaskTile(
        task: items[i],
        isDark: isDark,
        onTap: () => Navigator.of(ctx).pop(items[i]),
      ),
    );
  }
}

// ─── Task tile
/// Row for one pickable task or shift: icon, name, optional shift name and stage line.
class _TaskTile extends StatelessWidget {
  final ProjectItem task;
  final bool isDark;
  final VoidCallback onTap;

  const _TaskTile({
    required this.task,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.04)
                : Colors.grey[50],
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.07)
                  : Colors.grey[200]!,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              // Task icon
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: primaryColor.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedTask01,
                    size: 20,
                    color: primaryColor,
                  ),
                ),
              ),
              const SizedBox(width: 14),

              // Task name + stage
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    // Odoo 20: which shift of the task.
                    if (task.shiftName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        task.shiftName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                      ),
                    ],
                    if (task.stageName.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        task.stageName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.grey[400] : Colors.grey[500],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: isDark ? Colors.grey[500] : Colors.grey[400],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
