import '../../../shared/widgets/animations/animations.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../model/employee_model.dart';

/// List card for one assignee (employee, equipment or placeholder entry).
///
/// Shows the avatar, name, job-title badge, phone and email, with italic
/// placeholders when the phone or email is missing.
class AssigneeCard extends StatelessWidget {
  final AssigneeModel assignee;
  final bool isDark;

  const AssigneeCard({super.key, required this.assignee, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final bg = isDark ? AppColors.cardDark : Colors.white;
    final nameColor = primaryColor;
    final metaColor = isDark ? Colors.grey[300]! : Colors.grey[600]!;

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.05),
              offset: const Offset(0, 6),
              blurRadius: 16,
              spreadRadius: 2,
            ),
        ],
      ),
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AssigneeAvatar(assignee: assignee, size: 50),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Name + job badge row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text(
                        assignee.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: nameColor,
                          letterSpacing: -0.1,
                        ),
                      ),
                    ),
                    if (assignee.jobTitle.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: primaryColor.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(
                            color: primaryColor.withValues(alpha: 0.20),
                            width: 1,
                          ),
                        ),
                        child: Text(
                          assignee.jobTitle,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: primaryColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),

                const SizedBox(height: 6),

                _MetaRow(
                  label: assignee.phone.isNotEmpty
                      ? assignee.phone
                      : 'No number available',
                  isEmpty: assignee.phone.isEmpty,
                  color: metaColor,
                ),

                const SizedBox(height: 4),

                _MetaRow(
                  label: assignee.email.isNotEmpty
                      ? assignee.email
                      : 'No mail available',
                  isEmpty: assignee.email.isEmpty,
                  color: metaColor,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Meta row ─────────────────────────────────────────────────────────────────

/// Single-line meta text (phone or email); rendered dimmed and italic when [isEmpty].
class _MetaRow extends StatelessWidget {
  final String label;
  final Color color;
  final bool isEmpty;

  const _MetaRow({
    required this.label,
    required this.color,
    this.isEmpty = false,
  });

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: isEmpty ? color.withValues(alpha: 0.5) : color,
        fontStyle: isEmpty ? FontStyle.italic : FontStyle.normal,
      ),
    );
  }
}

// ── Avatar ────────────────────────────────────────────────────────────────────

/// Circular avatar for an assignee.
///
/// Uses an icon for equipment, "Open Shifts" and unassigned entries, the decoded
/// photo when available, and falls back to initials otherwise.
class AssigneeAvatar extends StatelessWidget {
  final AssigneeModel assignee;
  final double size;

  const AssigneeAvatar({super.key, required this.assignee, required this.size});

  @override
  Widget build(BuildContext context) {
    // Equipment (a crane, a laptop...) and the "Open Shifts" entry have no
    // photo: show an icon instead.
    if (assignee.isMaterial || assignee.isOpenShifts || assignee.isUnassigned) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: primaryColor.withValues(alpha: 0.10),
        ),
        child: Icon(
          assignee.isOpenShifts
              ? Icons.event_available_rounded
              : assignee.isUnassigned
              ? Icons.person_off_outlined
              : Icons.handyman_rounded,
          size: size * 0.46,
          color: primaryColor,
        ),
      );
    }
    if (assignee.avatar.isNotEmpty) {
      return ClipOval(
        child: Image.memory(
          Uint8List.fromList(assignee.avatar),
          frameBuilder: fadeInFrame,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, e, s) => _Initials(name: assignee.name, size: size),
        ),
      );
    }
    return _Initials(name: assignee.name, size: size);
  }
}

/// Circle showing up to two uppercase initials of [name]; used when there is no photo.
class _Initials extends StatelessWidget {
  final String name;
  final double size;
  const _Initials({required this.name, required this.size});

  @override
  Widget build(BuildContext context) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .map((w) => w.isNotEmpty ? w[0].toUpperCase() : '')
        .join();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: primaryColor.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: TextStyle(
          fontSize: size * 0.34,
          fontWeight: FontWeight.w700,
          color: primaryColor,
        ),
      ),
    );
  }
}
