import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Reusable status badge — PDF §05 spec: radius 18, bg 12% opacity, 11sp w600.
class StatusBadge extends StatelessWidget {
  final String status;
  final StatusBadgeStyle? style;

  const StatusBadge({
    super.key,
    required this.status,
    this.style,
  });

  factory StatusBadge.transfer(String state) =>
      StatusBadge(status: state, style: _transferStyle(state));

  factory StatusBadge.order(String state) =>
      StatusBadge(status: state, style: _orderStyle(state));

  factory StatusBadge.invoice(String state) =>
      StatusBadge(status: state, style: _invoiceStyle(state));

  factory StatusBadge.task(String state) =>
      StatusBadge(status: state, style: _taskStyle(state));

  // ── Transfer ──────────────────────────────────────────────────────────────
  static StatusBadgeStyle _transferStyle(String state) {
    switch (state.toLowerCase()) {
      case 'draft':
        return StatusBadgeStyle(label: 'Draft',     color: AppColors.statusGrey);
      case 'waiting':
      case 'confirmed':
        return StatusBadgeStyle(label: 'Waiting',   color: AppColors.taskPlanned);
      case 'assigned':
        return StatusBadgeStyle(label: 'Ready',     color: AppColors.statusBlue);
      case 'done':
        return StatusBadgeStyle(label: 'Done',      color: AppColors.statusGreen);
      case 'cancel':
      case 'cancelled':
        return StatusBadgeStyle(label: 'Cancelled', color: AppColors.statusRed);
      default:
        return StatusBadgeStyle(label: state,       color: AppColors.statusGrey);
    }
  }

  // ── Order ─────────────────────────────────────────────────────────────────
  static StatusBadgeStyle _orderStyle(String state) {
    switch (state.toLowerCase()) {
      case 'draft':
        return StatusBadgeStyle(label: 'Draft',       color: AppColors.statusOrange);
      case 'sent':
        return StatusBadgeStyle(label: 'Sent',        color: AppColors.statusBlue);
      case 'sale':
        return StatusBadgeStyle(label: 'Sale Order',  color: AppColors.statusGreen);
      case 'done':
        return StatusBadgeStyle(label: 'Done',        color: AppColors.statusTeal);
      case 'cancel':
        return StatusBadgeStyle(label: 'Cancelled',   color: AppColors.statusRed);
      default:
        return StatusBadgeStyle(label: state,         color: AppColors.statusGrey);
    }
  }

  // ── Invoice ───────────────────────────────────────────────────────────────
  static StatusBadgeStyle _invoiceStyle(String state) {
    switch (state.toLowerCase()) {
      case 'draft':
        return StatusBadgeStyle(label: 'Draft',      color: AppColors.statusOrange);
      case 'posted':
        return StatusBadgeStyle(label: 'Posted',     color: AppColors.statusBlue);
      case 'paid':
        return StatusBadgeStyle(label: 'Paid',       color: AppColors.statusGreen);
      case 'cancel':
        return StatusBadgeStyle(label: 'Cancelled',  color: AppColors.statusRed);
      default:
        return StatusBadgeStyle(label: state,        color: AppColors.statusGrey);
    }
  }

  // ── Task ──────────────────────────────────────────────────────────────────
  static StatusBadgeStyle _taskStyle(String state) {
    final s = state.toLowerCase();
    if (s.contains('progress') || s.contains('ongoing'))
      return StatusBadgeStyle(label: state, color: AppColors.taskInProgress);
    if (s.contains('done') || s.contains('complete') || s.contains('approve'))
      return StatusBadgeStyle(label: state, color: AppColors.taskDone);
    if (s.contains('cancel'))
      return StatusBadgeStyle(label: state, color: AppColors.taskCancelled);
    if (s.contains('plan'))
      return StatusBadgeStyle(label: state, color: AppColors.taskPlanned);
    if (s.contains('new'))
      return StatusBadgeStyle(label: state, color: AppColors.taskNew);
    return StatusBadgeStyle(label: state, color: AppColors.primary);
  }

  @override
  Widget build(BuildContext context) {
    final s = style ?? StatusBadgeStyle(label: status, color: AppColors.statusGrey);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: s.color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            s.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: s.color,
            ),
          ),
        ],
      ),
    );
  }
}

class StatusBadgeStyle {
  final String label;
  final Color color;
  const StatusBadgeStyle({required this.label, required this.color});
}
