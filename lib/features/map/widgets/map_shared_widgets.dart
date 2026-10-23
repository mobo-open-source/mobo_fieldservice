import 'package:flutter/material.dart';

import '../../../core/const/app_colors.dart';

/// ── Format helpers ────────────────────────────────────────────────────────────

String formatDistance(double meters) {
  if (meters <= 0) return '—';
  if (meters < 1000) return '${meters.round()} m';
  final km = meters / 1000;
  return km < 10 ? '${km.toStringAsFixed(1)} km' : '${km.round()} km';
}

String formatDuration(double seconds) {
  if (seconds <= 0) return '—';
  final mins = (seconds / 60).round();
  if (mins < 60) return '$mins min';
  final h = mins ~/ 60;
  final m = mins % 60;
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

String formatEta(double seconds) {
  if (seconds <= 0) return '';
  final arrival = DateTime.now().add(Duration(seconds: seconds.round()));
  final h = arrival.hour;
  final m = arrival.minute.toString().padLeft(2, '0');
  final suffix = h >= 12 ? 'PM' : 'AM';
  final hr12 = h % 12 == 0 ? 12 : h % 12;
  return '$hr12:$m $suffix';
}

bool isOverdue(String deadline) {
  final d = DateTime.tryParse(deadline);
  return d != null && d.isBefore(DateTime.now());
}

Color stageColor(String stage) {
  final s = stage.toLowerCase();
  if (s.contains('progress') || s.contains('ongoing')) return AppColors.taskInProgress;
  if (s.contains('done') || s.contains('complete')) return AppColors.taskDone;
  if (s.contains('cancel')) return AppColors.statusRed;
  if (s.contains('plan')) return AppColors.taskPlanned;
  if (s.contains('new')) return AppColors.statusBlue;
  return primaryColor;
}

/// ── StageBadge ────────────────────────────────────────────────────────────────

class MapStageBadge extends StatelessWidget {
  final String label;
  final Color color;

  const MapStageBadge({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

/// ── InfoChip ──────────────────────────────────────────────────────────────────

class MapInfoChip extends StatelessWidget {
  /// Builds the leading icon given the size/color this row already computes
  /// internally — a builder (not a bare `IconData`) so callers can use
  /// either a Material `Icon` or a `HugeIcon` here.
  final Widget Function(double size, Color color) icon;
  final String text;
  final bool isDark;
  final bool accent;
  final int maxLines;

  const MapInfoChip({
    super.key,
    required this.icon,
    required this.text,
    required this.isDark,
    this.accent = false,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = accent
        ? AppColors.statusRed
        : (isDark ? Colors.white70 : Colors.black54);
    final bgColor = accent
        ? AppColors.statusRed.withValues(alpha: 0.08)
        : (isDark
            ? Colors.white.withValues(alpha: 0.07)
            : Colors.black.withValues(alpha: 0.04));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(8)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon(12, textColor),
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 160),
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: textColor, fontWeight: FontWeight.w500),
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// ── InfoRow ───────────────────────────────────────────────────────────────────

class MapInfoRow extends StatelessWidget {
  /// Builds the leading icon given the size/color this row already computes
  /// internally — a builder (not a bare `IconData`) so callers can use
  /// either a Material `Icon` or a `HugeIcon` here.
  final Widget Function(double size, Color color) icon;
  final String text;
  final bool isDark;
  final Color? textColor;
  final int maxLines;

  const MapInfoRow({
    super.key,
    required this.icon,
    required this.text,
    required this.isDark,
    this.textColor,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    final color = textColor ?? (isDark ? Colors.white54 : Colors.black54);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        icon(13, isDark ? Colors.white38 : Colors.black38),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 12, color: color),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// ── OpenTaskButton ────────────────────────────────────────────────────────────

class MapOpenTaskButton extends StatelessWidget {
  final VoidCallback onTap;
  final bool loading;
  final double? height;
  final double fontSize;

  const MapOpenTaskButton({
    super.key,
    required this.onTap,
    required this.loading,
    this.height,
    this.fontSize = 13,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ElevatedButton(
      onPressed: loading ? null : onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: primaryColor,
        disabledBackgroundColor: AppColors.buttonDisabledBg(isDark),
        foregroundColor: Colors.white,
        disabledForegroundColor: AppColors.buttonDisabledFg,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 11),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        minimumSize: Size(double.infinity, height ?? 0),
      ),
      child: loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white,
              ),
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.open_in_new_rounded, size: 15),
                const SizedBox(width: 6),
                Text(
                  'Open Task',
                  style: TextStyle(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
    );
  }
}

/// ── NavigateButton ────────────────────────────────────────────────────────────

class MapNavigateButton extends StatelessWidget {
  final VoidCallback onTap;

  const MapNavigateButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 44,
      child: OutlinedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? AppColors.cardDark : Colors.white,
          foregroundColor: primaryColor,
          elevation: 0,
          side: const BorderSide(color: primaryColor, width: 1),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          minimumSize: const Size.fromHeight(44),
        ),
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.navigation_rounded, size: 16),
            SizedBox(width: 6),
            Text('Start', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
          ],
        ),
      ),
    );
  }
}
