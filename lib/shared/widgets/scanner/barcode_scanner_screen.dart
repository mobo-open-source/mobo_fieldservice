import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../core/const/app_colors.dart';
import '../../../core/services/runtime_permission_service.dart';

/// Full-screen barcode scanner. Pops with the first code read, or null if
/// the user closes it / camera access is denied.
class BarcodeScannerScreen extends StatefulWidget {
  const BarcodeScannerScreen({super.key});

  /// Asks for camera access first, then opens the scanner.
  static Future<String?> scan(BuildContext context) async {
    final ok = await RuntimePermissionService.requestCameraPermission(context);
    if (!ok || !context.mounted) return null;
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const BarcodeScannerScreen(),
      ),
    );
  }

  @override
  State<BarcodeScannerScreen> createState() => _BarcodeScannerScreenState();
}

/// State for [BarcodeScannerScreen]; owns the camera controller and pops on the first successful read.
class _BarcodeScannerScreenState extends State<BarcodeScannerScreen> {
  /// Camera controller; ignores repeated detections of the same code and uses the back camera.
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    facing: CameraFacing.back,
  );
  /// Set once a code has been returned so later detections are ignored.
  bool _handled = false;
  /// Whether the torch (flashlight) is currently on.
  bool _torchOn = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Handles a detection by popping the screen with the first non-empty barcode value.
  ///
  /// Triggers a haptic tap and ignores any further captures once handled.
  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final b in capture.barcodes) {
      final value = b.rawValue?.trim();
      if (value != null && value.isNotEmpty) {
        _handled = true;
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final side = (size.shortestSide * 0.72).clamp(200.0, 340.0);
    // Wide-ish frame suits 1D barcodes as well as QR codes.
    final window = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.42),
      width: side,
      height: side * 0.72,
    );

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            scanWindow: window,
            errorBuilder: (context, error, _) => Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'The camera could not be started.\nPlease check camera access and try again.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
              ),
            ),
          ),
          // Dimmed surround with a clear scan window.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: _ScanOverlayPainter(window)),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  _RoundButton(
                    icon: HugeIcons.strokeRoundedCancel01,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  _RoundButton(
                    icon: HugeIcons.strokeRoundedFlashlight,
                    active: _torchOn,
                    onTap: () async {
                      await _controller.toggleTorch();
                      if (mounted) setState(() => _torchOn = !_torchOn);
                    },
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            top: window.bottom + 28,
            child: const Column(
              children: [
                Text(
                  'Scan product barcode',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Hold the code inside the frame',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Circular translucent icon button used for the close and torch actions.
class _RoundButton extends StatelessWidget {
  /// HugeIcons icon data to display.
  final List<List<dynamic>> icon;
  /// Called when the button is tapped.
  final VoidCallback onTap;
  /// Whether the button is highlighted with the brand colour (e.g. torch on).
  final bool active;
  const _RoundButton({
    required this.icon,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? primaryColor : Colors.white24,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 46,
          height: 46,
          child: Center(
            child: HugeIcon(icon: icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }
}

/// Paints the dimmed camera surround, with a clear rounded scan window and corner brackets.
class _ScanOverlayPainter extends CustomPainter {
  /// Rectangle of the clear scan window, in the painter's coordinate space.
  final Rect window;
  const _ScanOverlayPainter(this.window);

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(window, const Radius.circular(18));
    final dim = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(rrect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.6));

    // Corner brackets.
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const len = 28.0;
    final r = window;
    void corner(Offset c, double dx, double dy) {
      canvas.drawLine(c, c + Offset(dx * len, 0), p);
      canvas.drawLine(c, c + Offset(0, dy * len), p);
    }

    corner(r.topLeft, 1, 1);
    corner(r.topRight, -1, 1);
    corner(r.bottomLeft, 1, -1);
    corner(r.bottomRight, -1, -1);
  }

  @override
  bool shouldRepaint(_ScanOverlayPainter old) => old.window != window;
}
