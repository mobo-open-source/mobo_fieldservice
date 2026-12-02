import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../core/const/app_colors.dart';
import 'package:mobo_feild_service/core/const/app_colors.dart';

// ── Pin shape ─────────────────────────────────────────────────────────────────

/// Teardrop-shaped map pin drawn with [MapPinPainter], with [child] centred in its head.
///
/// Optionally shows a small count [badge] for pins that hold several tasks.
class MapPinShape extends StatelessWidget {
  /// Whether the pin is the selected one (filled with the brand colour instead of white).
  final bool isSelected;
  /// Content drawn inside the pin head, e.g. an icon.
  final Widget child;
  /// Task count shown as a corner badge when greater than 1 (capped at "9+").
  final int? badge;

  /// The position only locates the town / postcode, not the exact address:
  /// drawn with an amber outline so it isn't mistaken for a precise pin.
  final bool approximate;

  const MapPinShape({
    super.key,
    required this.isSelected,
    required this.child,
    this.badge,
    this.approximate = false,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        CustomPaint(
          painter: MapPinPainter(isSelected: isSelected, approximate: approximate),
          child: Padding(
            padding: EdgeInsets.only(bottom: isSelected ? 18 : 15),
            child: Center(child: child),
          ),
        ),
        if (badge != null && badge! > 1)
          Positioned(
            top: -4,
            right: -4,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: AppColors.taskPlanned,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: Center(
                child: Text(
                  badge! > 9 ? '9+' : '$badge',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Paints the pin outline, fill and drop shadow for [MapPinShape].
///
/// The selected pin is solid brand colour; unselected pins are white with a
/// brand outline. Approximate pins use an amber outline instead.
class MapPinPainter extends CustomPainter {
  /// Whether to draw the selected (filled) style.
  final bool isSelected;
  /// Whether to draw the amber outline marking an approximate location.
  final bool approximate;
  const MapPinPainter({required this.isSelected, this.approximate = false});

  /// Draws the shadow, then the pin path (an oval head with a tapered tip), then its outline.
  @override
  void paint(Canvas canvas, Size size) {
    final fillColor = isSelected ? primaryColor : Colors.white;
    final paint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = approximate ? AppColors.taskPlanned : primaryColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = isSelected ? 0 : 2.5;
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.22)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final cx = size.width / 2;
    final headR = size.width * 0.42;
    final tipY = size.height - 2;
    final headCY = headR + (isSelected ? 2.0 : 1.5);

    final path = ui.Path();
    path.addOval(Rect.fromCircle(center: Offset(cx, headCY), radius: headR));
    path.moveTo(cx - headR * 0.35, headCY + headR * 0.75);
    path.quadraticBezierTo(cx, tipY + 2, cx + headR * 0.35, headCY + headR * 0.75);
    path.close();

    canvas.drawPath(path.shift(const Offset(0, 2)), shadowPaint);
    canvas.drawPath(path, paint);
    if (!isSelected) canvas.drawPath(path, borderPaint);
    if (approximate && isSelected) {
      canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.taskPlanned
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5,
      );
    }
  }

  /// Repaints only when the selected or approximate style changes.
  @override
  bool shouldRepaint(MapPinPainter old) =>
      old.isSelected != isSelected || old.approximate != approximate;
}

// ── Destination pin ───────────────────────────────────────────────────────────

/// Flag icon used inside the destination pin shown during navigation.
class MapDestinationPinChild extends StatelessWidget {
  const MapDestinationPinChild({super.key});

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.flag_rounded, size: 18, color: Colors.white);
  }
}

// ── Cluster pin child ─────────────────────────────────────────────────────────

/// Task icon used inside a task pin; white when selected, brand coloured otherwise.
class MapClusterPinChild extends StatelessWidget {
  /// Whether the enclosing pin is selected.
  final bool isSelected;

  const MapClusterPinChild({super.key, required this.isSelected});

  @override
  Widget build(BuildContext context) {
    return HugeIcon(
      icon: HugeIcons.strokeRoundedTask01,
      size: isSelected ? 20 : 17,
      color: isSelected ? Colors.white : primaryColor,
    );
  }
}

// ── User location dot ─────────────────────────────────────────────────────────

/// The user's position: a blue dot with a soft pulsing ring, and a heading
/// arrow while they are moving (like the native maps apps).
class MapUserDot extends StatefulWidget {
  /// Direction of travel in degrees; null while stationary, which shows a plain dot instead of an arrow.
  final double? heading;

  const MapUserDot({super.key, this.heading});

  @override
  State<MapUserDot> createState() => _MapUserDotState();
}

/// State for [MapUserDot]; owns the repeating animation of the pulsing ring.
class _MapUserDotState extends State<MapUserDot>
    with SingleTickerProviderStateMixin {
  /// Drives the expanding, fading ring around the dot; repeats continuously.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF2563EB);
    return SizedBox(
      width: 64,
      height: 64,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Expanding, fading ring.
          AnimatedBuilder(
            animation: _pulse,
            builder: (_, _) {
              final t = Curves.easeOut.transform(_pulse.value);
              return Container(
                width: 22 + 40 * t,
                height: 22 + 40 * t,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: blue.withValues(alpha: 0.28 * (1 - t)),
                ),
              );
            },
          ),
          if (widget.heading != null)
            Transform.rotate(
              angle: widget.heading! * 3.1415926535 / 180,
              child: const Icon(
                Icons.navigation_rounded,
                color: blue,
                size: 36,
                shadows: [
                  Shadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 2)),
                ],
              ),
            )
          else
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: blue,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [
                  BoxShadow(
                    color: blue.withValues(alpha: 0.45),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ── Group bubble ──────────────────────────────────────────────────────────────

/// Several nearby pins merged while zoomed out: a round bubble with the
/// number of tasks inside. Tapping it zooms in on them.
class MapGroupBubble extends StatelessWidget {
  /// Number of tasks represented by the bubble (shown as "99+" above 99).
  final int count;
  /// Whether any grouped task has only an approximate location (amber border).
  final bool approximate;

  const MapGroupBubble({super.key, required this.count, this.approximate = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: primaryColor,
        border: Border.all(
          color: approximate ? AppColors.taskPlanned : Colors.white,
          width: 3,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
