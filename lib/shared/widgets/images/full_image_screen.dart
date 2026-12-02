import '../animations/animations.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

/// Full-screen viewer for an in-memory image with pinch-zoom (1x to 5x) and
/// double-tap zoom.
///
/// The app bar shows [imageName] when given, otherwise [title]; both lines are
/// shown when they differ.
class FullImageScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String? title;
  final String? imageName;

  const FullImageScreen({
    super.key,
    required this.imageBytes,
    this.title,
    this.imageName,
  });

  @override
  State<FullImageScreen> createState() => _FullImageScreenState();
}

/// State for [FullImageScreen]; holds the zoom transformation and the last
/// double-tap position.
class _FullImageScreenState extends State<FullImageScreen> {
  final TransformationController _transformationController =
      TransformationController();
  TapDownDetails? _doubleTapDetails;
  static const double _zoomScale = 2.5;

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  /// Toggles zoom: resets to the original size when zoomed, otherwise zooms in
  /// to [_zoomScale] around the last double-tap position.
  void _handleDoubleTap() {
    final matrix = _transformationController.value;
    if (matrix != Matrix4.identity()) {
      _transformationController.value = Matrix4.identity();
    } else if (_doubleTapDetails != null) {
      final position = _doubleTapDetails!.localPosition;
      _transformationController.value = Matrix4.identity()
        ..translate(
          -position.dx * (_zoomScale - 1),
          -position.dy * (_zoomScale - 1),
        )
        ..scale(_zoomScale);
    }
  }

  /// Returns the app bar title: the image name if set, else the title, else
  /// "Image".
  String _getDisplayTitle() {
    if (widget.imageName != null && widget.imageName!.isNotEmpty) {
      return widget.imageName!;
    }
    return widget.title ?? 'Image';
  }

  /// Builds the scaffold with the zoomable image and an error icon fallback.
  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final displayTitle = _getDisplayTitle();

    return Scaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              displayTitle,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            if (widget.title != null &&
                widget.imageName != null &&
                widget.title != widget.imageName)
              Text(
                widget.title!,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: HugeIcon(
            icon:
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        foregroundColor: Theme.of(context).primaryColor,
        elevation: 0,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            GestureDetector(
              onDoubleTapDown: (details) => _doubleTapDetails = details,
              onDoubleTap: _handleDoubleTap,
              child: SizedBox.expand(
                child: InteractiveViewer(
                  transformationController: _transformationController,
                  minScale: 1.0,
                  maxScale: 5.0,
                  boundaryMargin: EdgeInsets.zero,
                  constrained: true,
                  child: Image.memory(
                    widget.imageBytes,
          frameBuilder: fadeInFrame,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) => Center(
                      child: Icon(
                        Icons.error,
                        color: isDark ? Colors.red[300] : Colors.red,
                        size: 48,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
