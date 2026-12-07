import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../features/dashboard/provider/timesheet_provider.dart';

/// A small "live timer" corner tab that hugs a card's bottom-right corner,
/// shown only on the one task card whose timer is currently running.
///
/// Wrap the card in a `Stack` and add this as `Positioned(bottom: 0,
/// right: 0, ...)`; it renders nothing when this task isn't the active timer.
///
/// Performance: [TimesheetProvider] ticks `notifyListeners()` once a
/// second while a timer runs. [Selector] rebuilds only this badge, not
/// every card in the list.
class CornerTimerBadge extends StatelessWidget {
  /// Id of the task (or shift, see [isShift]) this badge belongs to.
  final int taskId;
  /// Corner radius of the host card, used to round the badge's bottom-right
  /// corner so it sits flush.
  final double cardRadius;

  /// Odoo 20: [taskId] is a shift (see `ProjectItem.isShift`).
  final bool isShift;

  const CornerTimerBadge({
    super.key,
    required this.taskId,
    this.cardRadius = 16,
    this.isShift = false,
  });

  /// `MM:SS` under an hour; `Xh Ym` from an hour onward.
  static String _fmt(Duration d) {
    String tw(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    if (h > 0) return '${h}h ${m}m';
    return '${tw(m)}:${tw(d.inSeconds.remainder(60))}';
  }

  /// Shows the elapsed time when the running timer belongs to [taskId], and
  /// nothing otherwise, animating in and out.
  ///
  /// Subscribes to the active-timer state only, so the badge rebuilds on every
  /// tick while the rest of the card does not.
  @override
  Widget build(BuildContext context) {
    return Selector<TimesheetProvider, (bool, Duration, bool)>(
      selector: (_, p) => (
        p.isRunningOn(taskId, shift: isShift),
        p.activeElapsed,
        p.isTimerPaused,
      ),
      builder: (context, data, _) {
        final (isActive, elapsed, isPaused) = data;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: anim,
            alignment: Alignment.bottomRight,
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: !isActive
              ? const SizedBox.shrink(key: ValueKey('no-timer-badge'))
              : _CornerRibbon(
                  key: const ValueKey('timer-badge'),
                  label: _fmt(elapsed),
                  isPaused: isPaused,
                  cardRadius: cardRadius,
                ),
        );
      },
    );
  }
}

/// The visible tab: the [label] time on a coloured background with a pulsing dot,
/// or a pause icon and a different colour when [isPaused].
class _CornerRibbon extends StatefulWidget {
  /// Formatted elapsed time to display.
  final String label;
  /// Whether the timer is paused.
  final bool isPaused;
  /// Corner radius of the host card.
  final double cardRadius;

  const _CornerRibbon({
    super.key,
    required this.label,
    required this.isPaused,
    required this.cardRadius,
  });

  @override
  State<_CornerRibbon> createState() => _CornerRibbonState();
}

/// State for [_CornerRibbon]; drives the pulsing dot.
class _CornerRibbonState extends State<_CornerRibbon>
    with SingleTickerProviderStateMixin {
  /// Repeating animation that makes the live dot pulse.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Builds the rounded tab with the status dot / pause icon and the time.
  @override
  Widget build(BuildContext context) {
    final color = widget.isPaused ? AppColors.taskPlanned : primaryColor;
    return Material(
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.only(
          bottomRight: Radius.circular(widget.cardRadius),
          topLeft: const Radius.circular(14),
        ),
        child: Container(
          color: color,
          padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.isPaused)
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, _) => Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(
                        alpha: 0.45 + 0.45 * _pulse.value,
                      ),
                    ),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.only(right: 6),
                  child: Icon(
                    Icons.pause_rounded,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
              Text(
                widget.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
