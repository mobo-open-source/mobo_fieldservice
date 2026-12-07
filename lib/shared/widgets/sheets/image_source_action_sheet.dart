import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

/// "Take Photo" / "Choose from Gallery" bottom sheet — pulled out of two
/// near-identical copies (profile screen, profile detail screen) that
/// differed only in cosmetic background-color sourcing.
///
/// Selecting an option closes the sheet and then calls [onSourceSelected] with
/// the matching [ImageSource] (camera or gallery).
void showImageSourceActionSheet(
  BuildContext context, {
  required Future<void> Function(ImageSource source) onSourceSelected,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  showModalBottomSheet(
    context: context,
      useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    backgroundColor: Theme.of(context).scaffoldBackgroundColor,
    builder: (context) => SafeArea(top: false, child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: isDark ? Colors.grey[700] : Colors.grey[300],
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        InkWell(
          onTap: () {
            Navigator.pop(context);
            onSourceSelected(ImageSource.camera);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedCamera02,
                  size: 24,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                const SizedBox(width: 16),
                const Text('Take Photo', style: TextStyle(fontSize: 16)),
              ],
            ),
          ),
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: isDark ? Colors.grey[800] : Colors.grey[200],
        ),
        InkWell(
          onTap: () {
            Navigator.pop(context);
            onSourceSelected(ImageSource.gallery);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedImageCrop,
                  size: 24,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                const SizedBox(width: 16),
                const Text('Choose from Gallery', style: TextStyle(fontSize: 16)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
      ],
    )),
  );
}
