import 'package:flutter/material.dart';
import 'package:flutter_rating_bar/flutter_rating_bar.dart';
import 'package:google_fonts/google_fonts.dart';
import '../services/review_service.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';
import '../../../shared/widgets/forms/dialog_input_decoration.dart';

/// Dialog asking the user to rate the app from 1 to 5 stars.
///
/// Ratings of 4 or more invoke [onGoodReview]; lower ratings reveal an optional
/// comment field and invoke [onBadReview]. Use [show] for the standard wiring to
/// `ReviewService`.
class CustomRatingDialog extends StatefulWidget {
  /// Called with the rating and comment when the user submits 4 or 5 stars.
  final Function(double, String) onGoodReview;
  /// Called with the rating and comment when the user submits 3 stars or fewer.
  final Function(double, String) onBadReview;

  const CustomRatingDialog({
    Key? key,
    required this.onGoodReview,
    required this.onBadReview,
  }) : super(key: key);

  @override
  _CustomRatingDialogState createState() => _CustomRatingDialogState();

  /// Shows the dialog and wires the callbacks to `ReviewService`.
  ///
  /// A good review disables future prompts and triggers the native review flow; a
  /// bad review starts the feedback cooldown and opens an email draft with the
  /// rating and comment.
  static Future<void> show(BuildContext context) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) => CustomRatingDialog(
        onGoodReview: (rating, comment) async {
          Navigator.pop(context);
          await ReviewService().neverAskAgain();
          ReviewService().forceRequestReview();
        },
        onBadReview: (rating, comment) async {
          if (context.mounted) Navigator.pop(context);
          await ReviewService().markFeedbackGiven();
          ReviewService().sendEmailFeedback(rating, comment);
        },
      ),
    );
  }
}

/// State for [CustomRatingDialog]; holds the selected rating and comment text.
class _CustomRatingDialogState extends State<CustomRatingDialog> {
  /// Currently selected star rating (defaults to 5).
  double _rating = 5.0;
  /// Controller for the optional comment field shown for low ratings.
  final TextEditingController _commentController = TextEditingController();

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  /// Builds the dialog: title, star bar, comment field (only below 4 stars), the
  /// Submit button that routes to the good/bad callback, and a Skip button.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      backgroundColor: isDark ? AppColors.textPrimary : Colors.white,
      child: SingleChildScrollView(
        // Added to handle keyboard/long content
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                "How’s your experience?",
                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              const SizedBox(height: 12),
              Text(

                  "Your feedback helps us improve\nand serve you better.",

                textAlign: TextAlign.center,
                style: GoogleFonts.manrope(
                  fontSize: 16,
                  color: isDark ? Colors.white70 : Colors.grey[600],
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 32),

              // Star Rating
              RatingBar.builder(
                initialRating: 5,
                minRating: 1,
                direction: Axis.horizontal,
                allowHalfRating: false,
                itemCount: 5,
                itemPadding: const EdgeInsets.symmetric(horizontal: 4.0),
                unratedColor: Colors.grey[200],
                itemSize: 45,
                itemBuilder: (context, _) =>
                const Icon(Icons.star_rounded, color: Color(0xFFFFC107)),
                onRatingUpdate: (rating) {
                  setState(() => _rating = rating);
                },
              ),

              // Conditional Feedback Logic
              AnimatedSize(
                // Smoothly expands when textfield appears
                duration: const Duration(milliseconds: 300),
                child: Visibility(
                  visible: _rating < 4,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 24),
                    child: TextField(
                      controller: _commentController,
                      maxLines: 3,
                      style: GoogleFonts.manrope(fontSize: 14),
                      decoration: dialogInputDecoration(
                        isDark: isDark,
                        hintText: 'Any comments or feedback? (Optional)',
                      ).copyWith(
                        hintStyle: GoogleFonts.manrope(color: Colors.grey),
                        contentPadding: const EdgeInsets.all(16),
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Submit Button
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton(
                  onPressed: () {
                    if (_rating >= 4) {
                      widget.onGoodReview(_rating, _commentController.text);
                    } else {
                      widget.onBadReview(_rating, _commentController.text);
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    // Mobo primary action in both themes.
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Text(
                    'Submit',
                    style: GoogleFonts.manrope(
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Skip Button
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  'Skip for Now',
                  style: GoogleFonts.manrope(
                    fontSize: 16,
                    color: Colors.grey[500],
                    fontWeight: FontWeight.w500,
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
