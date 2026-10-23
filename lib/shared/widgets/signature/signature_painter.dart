import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Shared freehand-signature painter + the gesture recognizer that lets a
/// signature canvas win the gesture arena immediately so a parent
/// scrollable never steals the drag. Used by both the worksheet's inline
/// signature field (`WorksheetScreen`) and the standalone
/// `SignatureCaptureSheet`.
class SignaturePainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final Color color;

  const SignaturePainter({required this.strokes, required this.color});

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

  @override
  bool shouldRepaint(SignaturePainter old) => true;
}

/// Wins the gesture arena immediately so the parent scroll never steals the
/// drag.
class EagerPanGestureRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}
