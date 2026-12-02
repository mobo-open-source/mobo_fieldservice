import 'package:flutter/material.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Multiline description field with a mic toggle for speech-to-text —
/// pulled out of three near-identical copies (timesheet detail, add
/// timesheet, and the dashboard timesheet-entry sheet). The speech-to-text
/// engine itself stays with the caller; this widget only owns the text
/// field's mic-reactive styling and the toggle button.
class VoiceNoteField extends StatelessWidget {
  final TextEditingController controller;
  final bool isListening;
  final VoidCallback onToggleListening;
  final bool isDark;
  final String hintText;
  final int maxLines;
  final int minLines;

  const VoiceNoteField({
    super.key,
    required this.controller,
    required this.isListening,
    required this.onToggleListening,
    required this.isDark,
    this.hintText = 'Describe your task...',
    this.maxLines = 5,
    this.minLines = 5,
  });

  /// Builds the multiline text field with a mic button in its bottom-right
  /// corner; while [isListening] the field is tinted and outlined and shows a
  /// "Listening..." hint.
  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        TextField(
          controller: controller,
          maxLines: maxLines,
          minLines: minLines,
          style: TextStyle(
            fontSize: 14,
            color: isDark ? Colors.white : Colors.black87,
          ),
          decoration: InputDecoration(
            hintText: isListening ? 'Listening...' : hintText,
            hintStyle: TextStyle(
              fontSize: 14,
              color: isListening
                  ? primaryColor
                  : (isDark ? Colors.white38 : Colors.black38),
            ),
            filled: true,
            fillColor: isListening
                ? primaryColor.withValues(alpha: 0.04)
                : (isDark ? AppColors.inputFillDark : AppColors.inputFillLight),
            contentPadding: const EdgeInsets.fromLTRB(14, 14, 48, 14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: isListening
                  ? const BorderSide(color: primaryColor, width: 1.4)
                  : BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: primaryColor, width: 1.4),
            ),
          ),
        ),
        Positioned(
          right: 8,
          bottom: 8,
          child: GestureDetector(
            onTap: onToggleListening,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: isListening ? primaryColor : primaryColor.withValues(alpha: 0.10),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isListening ? Icons.mic : Icons.mic_none_rounded,
                size: 17,
                color: isListening ? Colors.white : primaryColor,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
