import 'package:mobo_feild_service/shared/widgets/loaders/mobo_loader.dart';
import '../../../shared/widgets/animations/animations.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import 'package:mobo_feild_service/shared/widgets/badges/task_status_colors.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';

import '../model/dashboard_task_model.dart';
import '../provider/dashboard_task_provider.dart';
import '../services/location_map_service.dart';
import '../../tasks/services/task_service.dart';
import '../../tasks/pages/task_detail_screen.dart';

/// "My Tasks" section of the dashboard: a row of tab chips and a horizontally scrolling list of task cards.
///
/// State lives in [DashboardTaskProvider].
class DashboardTaskTabs extends StatelessWidget {
  const DashboardTaskTabs({super.key});

  @override
  Widget build(BuildContext context) => const _DashboardTaskTabsView();
}

/// Builds the title, the tab chip row and the tab content from [DashboardTaskProvider].
class _DashboardTaskTabsView extends StatelessWidget {
  const _DashboardTaskTabsView();

  /// Reloads the tasks by re-selecting the first tab and refreshing it.
  Future<void> _onRefresh(BuildContext context) async {
    final provider = context.read<DashboardTaskProvider>();
    await provider.selectTabAndRefresh(0);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = context.watch<DashboardTaskProvider>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'My Tasks',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(
              DashboardTaskProvider.tabs.length,
              (i) => _TabChip(
                label: DashboardTaskProvider.tabs[i],
                selected: p.tabIndex == i,
                isDark: isDark,
                onTap: () => context.read<DashboardTaskProvider>().selectTab(i),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        _TabContent(p: p, isDark: isDark),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// Selectable pill for one dashboard task tab; the selected chip is filled black.
class _TabChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _TabChip({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? Colors.black
              : (isDark ? Colors.grey[800] : Colors.white),
          border: Border.all(
            color: selected
                ? Colors.black
                : (isDark ? Colors.grey[600]! : Colors.grey[300]!),
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: selected ? FontWeight.bold : FontWeight.w600,
            color: selected
                ? Colors.white
                : (isDark ? Colors.grey[400] : Colors.grey[700]),
          ),
        ),
      ),
    );
  }
}

/// Content of the selected tab: shimmer cards while loading, an empty state, or the task cards.
///
/// Shows only the visible page of tasks, followed by a "Load More" card when more
/// exist.
class _TabContent extends StatelessWidget {
  final DashboardTaskProvider p;
  final bool isDark;

  const _TabContent({required this.p, required this.isDark});

  @override
  Widget build(BuildContext context) {
    if (p.isLoading) {
      return SizedBox(
        height: 280,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: 4,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, _) => _ShimmerTaskCard(isDark: isDark),
        ),
      );
    }

    if (p.tasks.isEmpty) {
      return Container(
        width: double.infinity,
        height: 260,
        decoration: BoxDecoration(
          color: isDark ? AppColors.cardDark : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.grey.shade200,
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Lottie.asset(
                'assets/lotties/empty ghost.json',
                width: 140,
                height: 140,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 4),
              Text(
                'No tasks found',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white38 : Colors.black45,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Nothing here for this stage',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? Colors.white24 : Colors.black26,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final totalTasks = p.tasks.length;
    final visibleCount = p.getVisibleCount(p.tabIndex);
    final showLoadMore = totalTasks > visibleCount;
    final itemCount = showLoadMore ? visibleCount + 1 : totalTasks;

    return SizedBox(
      height: 280,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: itemCount,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) {
          if (showLoadMore && i == visibleCount) {
            return _LoadMoreCard(
              isDark: isDark,
              onTap: () => p.loadMore(p.tabIndex),
            );
          }
          return _DashboardTaskCard(
            key: ValueKey(p.tasks[i].id),
            task: p.tasks[i],
            isDark: isDark,
          );
        },
      ),
    );
  }
}

/// Card at the end of the task list that reveals more tasks when tapped.
class _LoadMoreCard extends StatelessWidget {
  final bool isDark;
  final VoidCallback onTap;

  const _LoadMoreCard({required this.isDark, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 180,
        height: 270,
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: isDark ? AppColors.cardDark : Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.07),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Lottie.asset(
                'assets/lotties/location.json',
                width: 100,
                height: 100,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 12),
              Text(
                'Load More',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Show more tasks',
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.white38 : Colors.black45,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Loading placeholder shaped like [_DashboardTaskCard].
class _ShimmerTaskCard extends StatelessWidget {
  final bool isDark;
  const _ShimmerTaskCard({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final base = isDark ? AppColors.elevatedDark : AppColors.dividerLight;
    final highlight = isDark
        ? AppColors.shimmerHighDark
        : const Color(0xFFF5F5F5);

    return Shimmer.fromColors(
      baseColor: base,
      highlightColor: highlight,
      child: SizedBox(
        width: 180,
        height: 280,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Map image placeholder
              Container(
                height: 124,
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Stage badge row
                      Row(
                        children: [
                          Container(
                            width: 80,
                            height: 20,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(20),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            width: 44,
                            height: 14,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // Title line 1
                      Container(
                        width: double.infinity,
                        height: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(height: 6),

                      // Title line 2
                      Container(width: 120, height: 14, color: Colors.white),
                      const Spacer(),

                      // Time row
                      Container(width: 140, height: 12, color: Colors.white),
                      const SizedBox(height: 8),

                      // Location row
                      Container(width: 110, height: 12, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Card for one task: map preview, stage badge, priority stars, name, planned time and customer.
///
/// Tapping it loads the full task and opens the task detail screen.
class _DashboardTaskCard extends StatefulWidget {
  final DashboardTask task;
  final bool isDark;

  const _DashboardTaskCard({
    super.key,
    required this.task,
    required this.isDark,
  });

  @override
  State<_DashboardTaskCard> createState() => _DashboardTaskCardState();
}

/// State for [_DashboardTaskCard]; loads the map preview and handles navigation.
class _DashboardTaskCardState extends State<_DashboardTaskCard> {
  /// Map tile info for the pin, or null when the location could not be resolved.
  MapTileInfo? _tileInfo;
  /// Whether the map location is still being resolved.
  bool _mapLoading = true;
  /// Whether the full task is being fetched for navigation (blocks repeat taps).
  bool _navLoading = false;

  @override
  void initState() {
    super.initState();
    _loadMap();
  }

  /// Resolves the customer's map position (stored coordinates, else geocoded address).
  Future<void> _loadMap() async {
    final info = await LocationMapService.getTileInfo(
      widget.task.partnerAddress,
      lat: widget.task.partnerLat,
      lng: widget.task.partnerLng,
      parts: widget.task.addressParts,
    );
    if (mounted)
      setState(() {
        _tileInfo = info;
        _mapLoading = false;
      });
  }

  /// Fetches the full task and opens its detail screen; ignores taps while a fetch is running.
  Future<void> _navigateToDetail() async {
    if (_navLoading) return;
    setState(() => _navLoading = true);
    final provider = context.read<DashboardTaskProvider>();
    final task = await TaskService().fetchTaskById(
      widget.task.id,
      includeWarranty: provider.warrantyEnabled,
      includeWorksheet: provider.worksheetEnabled,
    );
    if (!mounted) return;
    setState(() => _navLoading = false);
    if (task != null) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TaskDetailScreen(task: task)),
      );
    }
  }

  /// Returns the badge colour for the stage named [stage].
  Color _stageColor(String stage) => TaskStatusColors.forStage(stage);

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final isDark = widget.isDark;
    final stageColor = _stageColor(task.statusLabel);

    return GestureDetector(
      onTap: _navigateToDetail,
      child: SizedBox(
        width: 180,
        height: 280,
        child: Stack(
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.cardDark : Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.07),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Map image
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(16),
                    ),
                    // 124 (not 140) leaves the info block room for a
                    // two-line name + time + location in the fixed 280px
                    // card without overflowing.
                    child: SizedBox(
                      height: 124,
                      width: double.infinity,
                      child: _buildMapImage(isDark, stageColor),
                    ),
                  ),

                  //Info
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Stage badge + priority star (stars sit flush
                          // with the card's right content edge)
                          Row(
                            children: [
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: task.statusLabel.isEmpty
                                      ? const SizedBox.shrink()
                                      : Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: stageColor.withValues(
                                              alpha: 0.12,
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                          ),
                                          child: Text(
                                            task.statusLabel,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: stageColor,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: List.generate(
                                  3,
                                  (i) => Icon(
                                    i < task.priority
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                    size: 14,
                                    color: i < task.priority
                                        ? AppColors.taskPlanned
                                        : (isDark
                                              ? Colors.white24
                                              : Colors.black26),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),

                          // Task name
                          Text(
                            task.name,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 8),

                          // Planned time: "9:00 AM → 11:00 AM"
                          if (task.scheduledStart.isNotEmpty ||
                              task.scheduledEnd.isNotEmpty)
                            Row(
                              children: [
                                Icon(
                                  Icons.access_time_rounded,
                                  size: 12,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    [
                                      if (task.scheduledStart.isNotEmpty)
                                        task.scheduledStart,
                                      if (task.scheduledEnd.isNotEmpty)
                                        task.scheduledEnd,
                                    ].join(' → '),
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? Colors.white54
                                          : Colors.black54,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          if (task.scheduledStart.isNotEmpty ||
                              task.scheduledEnd.isNotEmpty)
                            const SizedBox(height: 5),

                          // Location line
                          if (task.partnerName.isNotEmpty)
                            Row(
                              children: [
                                Icon(
                                  Icons.location_on_outlined,
                                  size: 13,
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.black38,
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    task.partnerName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark
                                          ? Colors.white38
                                          : Colors.black45,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

          ],
        ),
      ),
    );
  }

  /// Builds the card's map preview.
  ///
  /// Shows a loader while resolving, a "Location not set" message when the customer
  /// could not be placed, or a 3x3 grid of map tiles with a pin at the exact
  /// position inside the centre tile.
  Widget _buildMapImage(bool isDark, Color stageColor) {
    final bg = isDark ? AppColors.elevatedDark : const Color(0xFFF0F0F0);

    if (_mapLoading) {
      return Container(
        color: bg,
        child: const Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: MoboLoader(color: primaryColor),
          ),
        ),
      );
    }

    // No pin rather than a guessed one: the customer has no coordinates in
    // Odoo and their address couldn't be placed (in their own country).
    if (_tileInfo == null) {
      final hasAddress = widget.task.partnerAddress.trim().isNotEmpty;
      return Container(
        color: bg,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: primaryColor.withValues(alpha: 0.1),
              ),
              child: const Icon(
                Icons.location_off_outlined,
                size: 22,
                color: primaryColor,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Location not set',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              hasAddress ? 'Address couldn\'t be mapped' : 'No customer address',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
            ),
          ],
        ),
      );
    }

    // 3×3 grid of 256px tiles clipped to card width
    // Center tile contains the pin location
    final info = _tileInfo!;
    return ClipRect(
      child: OverflowBox(
        maxWidth: double.infinity,
        maxHeight: double.infinity,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            // 3×3 tile grid
            Column(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(3, (row) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: List.generate(3, (col) {
                    final dx = col - 1;
                    final dy = row - 1;
                    return CachedNetworkImage(
      fadeInDuration: Motion.standard,
      fadeOutDuration: Motion.quick,
                      imageUrl: info.tileUrl(dx, dy),
                      width: 256,
                      height: 256,
                      fit: BoxFit.cover,
                      httpHeaders: const {'User-Agent': 'MoboFieldService/1.0'},
                      placeholder: (_, _) =>
                          Container(width: 256, height: 256, color: bg),
                      errorWidget: (_, _, _) =>
                          Container(width: 256, height: 256, color: bg),
                    );
                  }),
                );
              }),
            ),
            // Pin at exact pixel position within 3×3 grid
            Positioned(
              left: 256 + info.pixelOffsetX - 12,
              top: 256 + info.pixelOffsetY - 28,
              child: Icon(
                Icons.location_on_rounded,
                size: 28,
                color: primaryColor,
                shadows: const [
                  Shadow(
                    color: Colors.black38,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
