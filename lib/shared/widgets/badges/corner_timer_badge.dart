import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/const/app_colors.dart';
import '../../../features/dashboard/provider/timesheet_provider.dart';

/// A small "live timer" ribbon that hugs a card's top-right corner, shown
/// only on the one task card whose timer is currently running — the
/// curved-corner badge style common in food-delivery/e-commerce app cards.
///
/// Wrap the card in a `Stack` and add this as a `Positioned.fill` (or
/// `Positioned(top: 0, right: 0, ...)`) sibling; it renders nothing when
/// this task isn't the active timer.
///
/// Performance: [TimesheetProvider] ticks `notifyListeners()` once a
/// second while a timer runs. Using `context.watch` here would rebuild
/// every card in a list every second; [Selector] instead rebuilds only
/// the one card whose derived `(isActive, elapsed, isPaused)` tuple
/// actually changed; its implementation is private to the file.
class CornerTimerBadge extends StatelessWidget {
  final int taskId;
  final double cardRadius;

  const CornerTimerBadge({
    super.key,
    required this.taskId,
    this.cardRadius = 16,
  });

  /// `MM:SS` under an hour (the common case, second-accurate); `Xh Ym`
  /// from an hour onward — the same compact format the Allocated/Effective
  /// Hours band elsewhere already uses for long durations. `HH:MM:SS`
  /// was stretching the ribbon noticeably wider than the rest of the card
  /// needed once a timer ran past an hour.
  static String _fmt(Duration d) {
    String tw(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    if (h > 0) return '${h}h ${m}m';
    final s = d.inSeconds.remainder(60);
    return '${tw(m)}:${tw(s)}';
  }

  @override
  Widget build(BuildContext context) {
    return Selector<TimesheetProvider, (bool, Duration, bool)>(
      selector: (_, p) => (
        p.isTimerRunning && p.activeTaskId == taskId,
        p.activeElapsed,
        p.isTimerPaused,
      ),
      builder: (context, data, _) {
        final (isActive, elapsed, isPaused) = data;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: anim,
            alignment: Alignment.topRight,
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

class _CornerRibbon extends StatefulWidget {
  final String label;
  final bool isPaused;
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

class _CornerRibbonState extends State<_CornerRibbon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.isPaused ? AppColors.taskPlanned : primaryColor;
    return Material(
      color: Colors.transparent,
      child: ClipRRect(
        borderRadius: BorderRadius.only(
          topRight: Radius.circular(widget.cardRadius),
          bottomLeft: const Radius.circular(14),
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
