import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

/// Dialog explaining that a module required by the app is not installed on the
/// Odoo server, with a button that closes it.
class RequiredModuleMissingDialog extends StatelessWidget {
  /// Server-provided explanation; shown as a single sentence (see [_sentence]).
  final String message;

  const RequiredModuleMissingDialog({
    super.key,
    this.message =
        'The required module is not installed on the server. Please contact your administrator to install it.',
  });

  /// The message can arrive as three paragraphs ("The \"Attendances\" app is
  /// not installed on the server.", "Required module (technical name):\n
  /// hr_attendance", "Please ask your administrator to install it."). They are
  /// folded into one sentence so the dialog reads as a single message.
  String get _sentence {
    final paragraphs = message
        .split(RegExp(r'\n\s*\n'))
        .map((e) => e.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (paragraphs.length < 2) return message.trim();

    String? module;
    final rest = <String>[];
    for (final para in paragraphs) {
      final m = RegExp(
        r'technical name\)?:?\s*(\S+)',
        caseSensitive: false,
      ).firstMatch(para);
      if (m != null) {
        module = m.group(1);
      } else {
        rest.add(para);
      }
    }
    final first = rest.first.replaceFirst(RegExp(r'[.\s]+$'), '');
    final moduleNote = module == null ? '' : ' (module: $module)';
    return '$first$moduleNote. Please contact your administrator to install it.';
  }

  /// Builds the dialog with an error title, the single-sentence message and a
  /// button that pops the root navigator.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: isDark ? AppColors.cardDark : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title
              Row(
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 26),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Required Module Missing',
                      style: GoogleFonts.manrope(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // One sentence, left-aligned
              Text(
                _sentence,
                textAlign: TextAlign.start,
                style: GoogleFonts.manrope(
                  fontSize: 14,
                  height: 1.5,
                  fontWeight: FontWeight.w500,
                  color: isDark ? Colors.white70 : Colors.black87,
                ),
              ),
              const SizedBox(height: 24),

              // Button
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context, rootNavigator: true).pop();
                  },
                  child: Text(
                    'Back to Login',
                    style: GoogleFonts.manrope(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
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

/// Shows [RequiredModuleMissingDialog] with [message]; it can only be closed
/// via its button.
Future<void> showRequiredModuleMissingDialog(BuildContext context, String message) {
  return showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => RequiredModuleMissingDialog(message: message),
  );
}
