import 'package:flutter/material.dart';
import 'package:flutter_snake_navigationbar/flutter_snake_navigationbar.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Shared between [AppBottomNav] (portrait) and [AppNavigationRail]
/// (landscape) so the two layouts can never drift out of sync on which
/// tabs exist or what order they're in.
const _navItems = [
  (icon: HugeIcons.strokeRoundedDashboardSquare02, label: 'Dashboard'),
  (icon: HugeIcons.strokeRoundedTask01,            label: 'Task'),
  (icon: HugeIcons.strokeRoundedUserGroup,         label: 'Assignees'),
  (icon: HugeIcons.strokeRoundedLocation01,        label: 'Map'),
  (icon: HugeIcons.strokeRoundedClock01,           label: 'Timesheet'),
];

class AppBottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTabSelected;

  const AppBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTabSelected,
  });

  static const _items = _navItems;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = AppColors.card(isDark);

    return SnakeNavigationBar.color(
      height: 64,
      elevation: 8,
      shadowColor: Colors.black26,
      behaviour: SnakeBarBehaviour.pinned,
      snakeShape: SnakeShape.indicator,

      backgroundColor: bgColor,
      snakeViewColor: AppColors.primary,
      selectedItemColor: AppColors.primary,
      unselectedItemColor: isDark ? Colors.white38 : AppColors.textHint,

      selectedLabelStyle: Theme.of(context).textTheme.bodySmall!.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 11,
          ),
      unselectedLabelStyle: Theme.of(context).textTheme.bodySmall!.copyWith(
            fontWeight: FontWeight.w400,
            fontSize: 11,
          ),
      showSelectedLabels: true,
      showUnselectedLabels: true,
      currentIndex: currentIndex,
      onTap: onTabSelected,
      items: List.generate(_items.length, (i) {
        final e = _items[i];
        final isActive = i == currentIndex;
        return BottomNavigationBarItem(
          icon: HugeIcon(
            icon: e.icon,
            color: isActive
                ? AppColors.primary
                : (isDark ? Colors.white38 : AppColors.textHint),
            size: 26,
          ),
          label: e.label,
        );
      }),
    );
  }
}

/// Landscape counterpart of [AppBottomNav] — a left-side icon rail, the
/// same shape most apps (GitHub's included) switch to once the screen is
/// wide enough that a strip along the bottom wastes the extra height a
/// rotated phone/tablet has instead. Same tabs, same order, same colors,
/// and the same "snake" indicator animation as the portrait bar (stretch
/// across the gap to the new tile, then snap back to a single tile) —
/// just running vertically and icon-only (no labels) to stay narrow,
/// since [SnakeNavigationBar] itself is hardcoded to a horizontal Row and
/// can't be reused here.
class AppNavigationRail extends StatefulWidget {
  final int currentIndex;
  final ValueChanged<int> onTabSelected;

  const AppNavigationRail({
    super.key,
    required this.currentIndex,
    required this.onTabSelected,
  });

  @override
  State<AppNavigationRail> createState() => _AppNavigationRailState();
}

class _AppNavigationRailState extends State<AppNavigationRail> {
  // Matches flutter_snake_navigationbar's SnakeView defaults, so the
  // landscape indicator feels like the same component as the portrait bar.
  static const _itemExtent = 64.0;
  static const _indicatorThickness = 4.0;
  static const _animationDuration = Duration(milliseconds: 200);
  static const _delayTransition = Duration(milliseconds: 50);
  static const _snakeCurve = Curves.easeInOut;

  late double _indicatorTop;
  late double _indicatorSpan;

  @override
  void initState() {
    super.initState();
    _indicatorTop = widget.currentIndex * _itemExtent;
    _indicatorSpan = _itemExtent;
  }

  @override
  void didUpdateWidget(covariant AppNavigationRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex) {
      _animateTo(oldWidget.currentIndex, widget.currentIndex);
    }
  }

  /// Stretches the indicator to span every tile between [from] and [to],
  /// then — after the stretch has had time to play out — snaps it back
  /// down to a single tile's height at [to]. Same two-step "snake" look as
  /// [SnakeView]'s `_goRight`/`_goLeft`, just along the vertical axis.
  void _animateTo(int from, int to) {
    final top = from < to ? from : to;
    final span = ((to - from).abs() + 1) * _itemExtent;
    setState(() {
      _indicatorTop = top * _itemExtent;
      _indicatorSpan = span;
    });

    Future.delayed(_animationDuration + _delayTransition, () {
      if (!mounted || widget.currentIndex != to) return;
      setState(() {
        _indicatorTop = to * _itemExtent;
        _indicatorSpan = _itemExtent;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final unselectedColor = isDark ? Colors.white38 : AppColors.textHint;

    return Container(
      width: 72,
      color: AppColors.card(isDark),
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: _animationDuration,
            curve: _snakeCurve,
            top: _indicatorTop,
            right: 0,
            width: _indicatorThickness,
            child: AnimatedContainer(
              duration: _animationDuration,
              curve: _snakeCurve,
              height: _indicatorSpan,
              decoration: const BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(4),
                ),
              ),
            ),
          ),
          Column(
            children: [
              for (int i = 0; i < _navItems.length; i++)
                _railTile(i, unselectedColor),
            ],
          ),
        ],
      ),
    );
  }

  Widget _railTile(int index, Color unselectedColor) {
    final item = _navItems[index];
    final isActive = index == widget.currentIndex;
    return SizedBox(
      width: 72,
      height: _itemExtent,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => widget.onTabSelected(index),
          child: Center(
            child: HugeIcon(
              icon: item.icon,
              color: isActive ? AppColors.primary : unselectedColor,
              size: 24,
            ),
          ),
        ),
      ),
    );
  }
}
