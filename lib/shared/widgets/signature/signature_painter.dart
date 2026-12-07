import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Shared freehand-signature painter + the gesture recognizer that lets a
/// signature canvas win the gesture arena immediately so a parent
/// scrollable never steals the drag. Used by both the worksheet's inline
/// signature field (`WorksheetScreen`) and the standalone
/// `SignatureCaptureSheet`.
class SignaturePainter extends CustomPainter {
  /// Strokes to draw; each inner list holds the points of one continuous drag.
  final List<List<Offset>> strokes;
  /// Ink colour of the strokes.
  final Color color;

  const SignaturePainter({required this.strokes, required this.color});

  /// Draws every stroke as a smoothed path of quadratic curves through the midpoints of consecutive points.
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    for (final stroke in strokes) {
      if (stroke.isEmpty) continue;
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      for (int i = 1; i < stroke.length; i++) {
        if (i < stroke.length - 1) {
          final mid = Offset(
            (stroke[i].dx + stroke[i + 1].dx) / 2,
            (stroke[i].dy + stroke[i + 1].dy) / 2,
          );
          path.quadraticBezierTo(stroke[i].dx, stroke[i].dy, mid.dx, mid.dy);
        } else {
          path.lineTo(stroke[i].dx, stroke[i].dy);
        }
      }
      canvas.drawPath(path, paint);
    }
  }

  /// Always repaints, since the stroke list is mutated in place while drawing.
  @override
  bool shouldRepaint(SignaturePainter old) => true;
}

/// Wins the gesture arena immediately so the parent scroll never steals the
/// drag.
class EagerPanGestureRecognizer extends PanGestureRecognizer {
  /// Accepts the gesture as soon as a pointer goes down, before the arena can reject it.
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
