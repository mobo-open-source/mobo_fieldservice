import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import '../../dashboard/model/dashboard_task_model.dart';
import '../../tasks/pages/task_detail_screen.dart';
import '../../tasks/services/task_service.dart';
import '../../../shared/widgets/snackbars/custom_snackbar.dart';
import 'map_shared_widgets.dart';

// ── Single task bottom card ───────────────────────────────────────────────────

/// Bottom card summarising one task of the selected pin.
///
/// Shows the stage, priority, name, customer, deadline and an approximate-location
/// warning, with actions to open the task or start navigation. When shown inside
/// [MapClusterSwiper] it also displays its position (e.g. "2 of 3").
class MapSingleTaskCard extends StatefulWidget {
  /// Task summarised by the card.
  final DashboardTask task;
  /// Whether the dark theme is active.
  final bool isDark;
  /// Called when the close button is tapped.
  final VoidCallback onClose;
  /// Called when navigation is requested and the task has usable coordinates; null disables the hand-off.
  final VoidCallback? onStartNavigation;
  /// Zero-based position of this card within a swiper, if any.
  final int? index;
  /// Number of cards in the swiper; the position badge shows only when greater than 1.
  final int? totalCount;

  const MapSingleTaskCard({
    super.key,
    required this.task,
    required this.isDark,
    required this.onClose,
    this.onStartNavigation,
    this.index,
    this.totalCount,
  });

  @override
  State<MapSingleTaskCard> createState() => _MapSingleTaskCardState();
}

/// State for [MapSingleTaskCard]; tracks whether the full task is being fetched.
class _MapSingleTaskCardState extends State<MapSingleTaskCard> {
  /// True while the full task is being fetched, which shows a loading state on the open button.
  bool _navLoading = false;

  /// Validates the task's location before delegating to [MapSingleTaskCard.onStartNavigation].
  ///
  /// Shows a warning when the task has no location at all, and an info message
  /// when it only has an address (no coordinates), since in-app routing needs
  /// coordinates.
  void _startNavigation() {
    final hasLocation = (widget.task.partnerLat != 0.0 &&
            widget.task.partnerLng != 0.0) ||
        widget.task.partnerAddress.isNotEmpty;
    if (!hasLocation) {
      CustomSnackbar.showWarning(context, 'No location available for this task');
      return;
    }
    if (widget.task.partnerLat == 0.0 && widget.task.partnerLng == 0.0) {
      CustomSnackbar.showInfo(
          context, 'Task has no coordinates — open in Google Maps instead');
      return;
    }
    widget.onStartNavigation?.call();
  }

  /// Fetches the full task by id and opens its detail screen.
  ///
  /// Ignored while a fetch is already running; does nothing if the task could not
  /// be loaded.
  Future<void> _openTask() async {
    if (_navLoading) return;
    setState(() => _navLoading = true);
    final task = await TaskService().fetchTaskById(widget.task.id);
    if (!mounted) return;
    setState(() => _navLoading = false);
    if (task != null) {
      Navigator.push(
          context, MaterialPageRoute(builder: (_) => TaskDetailScreen(task: task)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final isDark = widget.isDark;
    final color = stageColor(task.statusLabel);
    final cardBg = isDark ? AppColors.cardDark : Colors.white;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 24,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Stage + priority + close row
            Row(
              children: [
                if (widget.index != null &&
                    widget.totalCount != null &&
                    widget.totalCount! > 1) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: primaryColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: primaryColor.withValues(alpha: 0.3), width: 1),
                    ),
                    child: Text(
                      '${widget.index! + 1} of ${widget.totalCount}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: primaryColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (task.statusLabel.isNotEmpty)
                  MapStageBadge(label: task.statusLabel, color: color),
                const SizedBox(width: 8),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(
                    3,
                    (i) => Icon(
                      i < task.priority ? Icons.star_rounded : Icons.star_outline_rounded,
                      size: 13,
                      color: i < task.priority
                          ? AppColors.taskPlanned
                          : (isDark ? Colors.white24 : Colors.black26),
                    ),
                  ),
                ),
                const Spacer(),
                // Plain ✕, no filled circle; the whole 28px box is tappable.
                GestureDetector(
                  onTap: widget.onClose,
                  behavior: HitTestBehavior.opaque,
                  child: SizedBox(
                    width: 28,
                    height: 28,
                    child: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              task.name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
                height: 1.25,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (task.partnerName.isNotEmpty)
                  MapInfoChip(
                    icon: (size, color) => Icon(Icons.person_outline_rounded, size: size, color: color),
                    text: task.partnerName,
                    isDark: isDark,
                  ),
                if (task.deadline.isNotEmpty)
                  MapInfoChip(
                    icon: (size, color) => HugeIcon(icon: HugeIcons.strokeRoundedCalendar03, size: size, color: color),
                    text: task.deadline,
                    isDark: isDark,
                    accent: isOverdue(task.deadline),
                  ),
                // The pin only locates the town / postcode, not the door.
                if (task.locationApproximate)
                  MapInfoChip(
                    icon: (size, color) => Icon(Icons.location_searching_rounded, size: size, color: color),
                    text: 'Approximate location',
                    isDark: isDark,
                    accent: true,
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 4,
                  child: MapOpenTaskButton(onTap: _openTask, loading: _navLoading),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: MapNavigateButton(onTap: _startNavigation),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── Cluster swiper (multiple tasks at same pin) ───────────────────────────────

/// Bottom sheet content for the tasks at the selected pin.
///
/// Shows a single [MapSingleTaskCard] for one task, or a horizontally swipeable
/// page view of cards when several tasks share the location.
class MapClusterSwiper extends StatefulWidget {
  /// Tasks at the selected location.
  final List<DashboardTask> tasks;
  /// Whether the dark theme is active.
  final bool isDark;
  /// Called when the close button of a card is tapped.
  final VoidCallback onClose;
  /// Called with the task a user wants to navigate to; null disables the hand-off.
  final void Function(DashboardTask)? onStartNavigation;

  const MapClusterSwiper({
    super.key,
    required this.tasks,
    required this.isDark,
    required this.onClose,
    this.onStartNavigation,
  });

  @override
  State<MapClusterSwiper> createState() => _MapClusterSwiperState();
}

/// State for [MapClusterSwiper]; tracks the visible page so the sheet can resize to fit it.
class _MapClusterSwiperState extends State<MapClusterSwiper> {
  /// Controller of the card page view.
  late final PageController _pageController;
  /// Index of the page currently centred in the swiper.
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _pageController.addListener(_onPageChanged);
  }

  @override
  void dispose() {
    _pageController.removeListener(_onPageChanged);
    _pageController.dispose();
    super.dispose();
  }

  /// Updates [_currentPage] when the page view settles on a different page, triggering a resize.
  void _onPageChanged() {
    if (!mounted) return;
    final page = _pageController.page?.round() ?? 0;
    if (_currentPage != page) setState(() => _currentPage = page);
  }

  /// Estimates the height of [task]'s card in logical pixels.
  ///
  /// The pager needs a fixed height, so this approximates it from the title length
  /// and the number of info chips (each row of two chips adds one chip line).
  double _calculateCardHeight(DashboardTask task) {
    double height = 154.0;

    if (task.name.length > 28) {
      height += 46.0;
    } else {
      height += 24.0;
    }

    int chipCount = 0;
    if (task.partnerName.isNotEmpty) chipCount++;
    if (task.deadline.isNotEmpty) chipCount++;
    if (task.partnerAddress.isNotEmpty) chipCount++;
    if (task.locationApproximate) chipCount++;
    if (task.scheduledStart.isNotEmpty || task.scheduledEnd.isNotEmpty) chipCount += 2;

    if (chipCount <= 0) {
      height += 0.0;
    } else if (chipCount <= 2) {
      height += 40.0;
    } else if (chipCount <= 4) {
      height += 80.0;
    } else {
      height += 120.0;
    }

    return height + 24.0;
  }

  @override
  Widget build(BuildContext context) {
    final tasks = widget.tasks;
    if (tasks.isEmpty) return const SizedBox.shrink();

    if (tasks.length == 1) {
      return MapSingleTaskCard(
        task: tasks.first,
        isDark: widget.isDark,
        onClose: widget.onClose,
        onStartNavigation: widget.onStartNavigation == null
            ? null
            : () => widget.onStartNavigation!(tasks.first),
      );
    }

    final activeTask = tasks[_currentPage < tasks.length ? _currentPage : 0];
    final activeHeight = _calculateCardHeight(activeTask);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeInOutCubic,
          tween: Tween<double>(begin: activeHeight, end: activeHeight),
          builder: (context, height, child) =>
              SizedBox(height: height, child: child),
          child: PageView.builder(
            controller: _pageController,
            itemCount: tasks.length,
            itemBuilder: (context, index) => Align(
              alignment: Alignment.topCenter,
              child: MapSingleTaskCard(
                task: tasks[index],
                isDark: widget.isDark,
                onClose: widget.onClose,
                index: index,
                totalCount: tasks.length,
                onStartNavigation: widget.onStartNavigation == null
                    ? null
                    : () => widget.onStartNavigation!(tasks[index]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
