import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Self-contained timer card — ported exactly from mobo Timesheet's
/// "Project Overview" timer UI (`core/shared/widgets/timer_container.dart`).
///
/// Shows: project name + status chip (Live/Paused), task subtitle, elapsed
/// time inside a grey pill, a play/pause circle button, and Discard/Save
/// Entry action buttons. Manages its own pulse animation for the Live
/// indicator.
class TimerContainer extends StatefulWidget {
  /// Project name shown as the card heading.
  final String projectName;
  /// Optional task name shown under the project name; hidden when null or empty.
  final String? taskName;
  /// Elapsed time displayed in the large `HH:MM:SS` readout.
  final Duration elapsed;
  /// Whether the timer is running; the visuals are currently driven by [isPaused] alone.
  final bool isRunning;
  /// Whether the timer is paused; shows the "Paused" chip and a play icon instead of "Live" and pause.
  final bool isPaused;
  /// Called when the play/pause button is tapped.
  final VoidCallback onTogglePlayPause;
  /// Called when the Discard button is tapped.
  final VoidCallback onDiscard;
  /// Called when the Save Entry button is tapped.
  final VoidCallback onSave;
  /// Whether to render with the dark-theme colours.
  final bool isDark;
  /// Whether to draw the card chrome (background, border, shadow, padding); false renders the content bare.
  final bool showBorder;

  const TimerContainer({
    super.key,
    required this.projectName,
    required this.elapsed,
    required this.isRunning,
    required this.isPaused,
    required this.onTogglePlayPause,
    required this.onDiscard,
    required this.onSave,
    required this.isDark,
    this.taskName,
    this.showBorder = true,
  });

  @override
  State<TimerContainer> createState() => _TimerContainerState();
}

/// State for [TimerContainer]; owns the animation that pulses the Live indicator.
class _TimerContainerState extends State<TimerContainer>
    with SingleTickerProviderStateMixin {
  /// Repeating controller that drives the Live indicator pulse.
  late AnimationController _pulse;
  /// Eased 0.5 to 1.0 pulse value derived from [_pulse].
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(
      begin: 0.5,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  /// Formats [d] as zero-padded `HH:MM:SS`.
  String _fmt(Duration d) {
    String tw(int n) => n.toString().padLeft(2, '0');
    return '${tw(d.inHours)}:${tw(d.inMinutes.remainder(60))}:${tw(d.inSeconds.remainder(60))}';
  }

  /// Builds the card: header with status chip, elapsed-time pill with play/pause button, and Discard / Save Entry buttons.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;

    final cardBg = AppColors.card(isDark);
    final elapsedBg = AppColors.inputFill(isDark);
    final timeColor = isDark ? Colors.white : AppColors.textPrimary;
    // Save is the Mobo primary action in both themes (it used to be black,
    // and white in dark mode).
    const saveBg = AppColors.primary;
    const saveFg = Colors.white;
    final statusColor = widget.isPaused
        ? AppColors.taskPlanned
        : AppColors.taskDone;

    return Container(
      decoration: widget.showBorder
          ? BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : Colors.grey.withValues(alpha: 0.15),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.20 : 0.05),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            )
          : null,
      padding: widget.showBorder ? const EdgeInsets.all(16) : EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // ── Header: project name + status chip ──────────────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.projectName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.manrope(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    if (widget.taskName != null &&
                        widget.taskName!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        widget.taskName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.manrope(
                          fontSize: 13,
                          color: isDark ? Colors.grey[400] : Colors.grey[500],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedBuilder(
                animation: _pulseAnim,
                builder: (_, _) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(
                      alpha: widget.isPaused
                          ? 0.12
                          : 0.08 + 0.10 * _pulseAnim.value,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: statusColor.withValues(
                            alpha: widget.isPaused ? 1.0 : _pulseAnim.value,
                          ),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        widget.isPaused ? 'Paused' : 'Live',
                        style: GoogleFonts.manrope(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ── Elapsed time row ─────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: elapsedBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ELAPSED',
                        style: GoogleFonts.manrope(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                          color: Colors.grey[500],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _fmt(widget.elapsed),
                        style: GoogleFonts.manrope(
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          color: timeColor,
                          letterSpacing: 1,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                // Play / Pause circle button — Material + InkWell for a
                // real ripple (the plain GestureDetector this replaced gave
                // no tap feedback at all until the state actually flipped,
                // which is what read as "laggy"), plus a scale+rotate
                // crossfade between the two icons instead of an instant cut.
                Material(
                  color: isDark ? Colors.white : AppColors.textPrimary,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: widget.onTogglePlayPause,
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 56,
                      height: 56,
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeIn,
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: anim,
                            child: RotationTransition(
                              turns: Tween<double>(
                                begin: 0.75,
                                end: 1,
                              ).animate(anim),
                              child: child,
                            ),
                          ),
                          child: Icon(
                            widget.isPaused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            key: ValueKey(widget.isPaused),
                            color: isDark ? Colors.black : Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // ── Action buttons ───────────────────────────────────────────────
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: widget.onDiscard,
                  // Mobo outline beside the Mobo Save (two-button footer).
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  label: Text(
                    'Discard',
                    style: GoogleFonts.manrope(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: const BorderSide(
                      color: AppColors.primary,
                      width: 1.5,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: widget.onSave,
                  icon: Icon(
                    Icons.check_circle_outline_rounded,
                    size: 16,
                    color: saveFg,
                  ),
                  label: Text(
                    'Save Entry',
                    style: GoogleFonts.manrope(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: saveFg,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: saveBg,
                    foregroundColor: saveFg,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
