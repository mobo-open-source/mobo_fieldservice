import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../model/task_model.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Converts the HTML of an Odoo `html` field into readable plain text.
/// Block tags become line breaks, list items get a bullet, remaining tags are
/// removed, common entities are decoded and runs of blank lines are collapsed.
String _stripHtml(String html) {
  var text = html
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?p[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?div[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?li[^>]*>', caseSensitive: false), '\n• ')
      .replaceAll(RegExp(r'</?(?:ul|ol)[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');

  text = text
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&apos;', "'");

  return text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

/// Body of the task detail "Description" tab.
/// Shows the task description as selectable plain text, or an empty-state
/// illustration when the task has no description.
class DescriptionContent extends StatelessWidget {
  /// Task whose description is displayed.
  final TaskModel task;
  /// Whether the dark theme colours are used.
  final bool isDark;
  const DescriptionContent({
    super.key,
    required this.task,
    required this.isDark,
  });

  @override
  /// Builds the empty state when [TaskModel.description] strips down to nothing,
  /// otherwise the description inside a rounded, selectable text box.
  Widget build(BuildContext context) {
    final plain = _stripHtml(task.description);

    if (plain.isEmpty) {
      return SizedBox(
        height: 300,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Lottie.asset(
                'assets/lotties/empty ghost.json',
                width: 130,
                height: 130,
                fit: BoxFit.contain,
              ),
              const SizedBox(height: 8),
              Text(
                'No description added',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white38 : Colors.black38,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Edit the task to add one.',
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

    final bgColor =
        isDark ? AppColors.inputFillDark : AppColors.inputFillLight;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Description',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
          const SizedBox(height: 12),
          // Fills remaining height of the parent card
          IntrinsicHeight(
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 180),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SelectableText(
                plain,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.75,
                  color: isDark ? Colors.white70 : const Color(0xFF374151),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
