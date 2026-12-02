import '../animations/animations.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/const/app_colors.dart';
import '../sheets/task_form_sheet_shell.dart';
import 'signature_painter.dart';

/// Result returned by [SignatureCaptureSheet]: the signature image and the signer's name.
class SignatureCaptureResult {
  /// Base64-encoded signature image (a drawn PNG, or the bytes of an uploaded image).
  final String base64Png;
  /// Trimmed name of the person who signed.
  final String signedBy;
  const SignatureCaptureResult({
    required this.base64Png,
    required this.signedBy,
  });
}

/// Standalone "customer signs on the technician's phone" capture sheet —
/// draw or upload a signature, enter the signer's name, save. Used for
/// Odoo 20 Planning visits, which store the signature directly on the
/// visit (`worksheet_signature`/`worksheet_signed_by`) instead of the
/// portal-webview flow 17-19 tasks use.
class SignatureCaptureSheet extends StatefulWidget {
  /// Whether to render with the dark-theme colours.
  final bool isDark;
  /// Name pre-filled in the "Signed by" field, if already known.
  final String? initialSignedBy;

  const SignatureCaptureSheet({
    super.key,
    required this.isDark,
    this.initialSignedBy,
  });

  /// Opens the sheet as a modal bottom sheet.
  ///
  /// Completes with the captured [SignatureCaptureResult], or null if dismissed.
  static Future<SignatureCaptureResult?> show(
    BuildContext context, {
    String? initialSignedBy,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<SignatureCaptureResult>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SignatureCaptureSheet(
        isDark: isDark,
        initialSignedBy: initialSignedBy,
      ),
    );
  }

  @override
  State<SignatureCaptureSheet> createState() => _SignatureCaptureSheetState();
}

/// State for [SignatureCaptureSheet]; holds the drawn strokes, signer name and rendered image.
class _SignatureCaptureSheetState extends State<SignatureCaptureSheet> {
  /// Strokes drawn so far; each stroke is the list of points of one drag.
  final List<List<Offset>> _strokes = [];
  /// Key of the drawing pad, used to read its laid-out size when rendering.
  final _canvasKey = GlobalKey();
  /// Controller for the "Signed by" name field.
  late final TextEditingController _nameCtrl;
  /// Base64 image of the current signature, or null until one is drawn or uploaded.
  String? _savedBase64;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialSignedBy ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  /// Size of the drawing pad, falling back to 300x180 before it has been laid out.
  Size get _canvasSize {
    final box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.size ?? const Size(300, 180);
  }

  /// Renders the drawn strokes onto a white background and stores them as a base64 PNG.
  ///
  /// Called at the end of every stroke so the saved image is always current.
  Future<void> _saveDrawing() async {
    final sz = _canvasSize;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, sz.width, sz.height));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, sz.width, sz.height),
      Paint()..color = Colors.white,
    );
    final painter = SignaturePainter(strokes: _strokes, color: Colors.black87);
    painter.paint(canvas, sz);
    final picture = recorder.endRecording();
    final img = await picture.toImage(sz.width.toInt(), sz.height.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) return;
    setState(() => _savedBase64 = base64Encode(bytes.buffer.asUint8List()));
  }

  /// Lets the user upload an existing signature image from the gallery.
  ///
  /// The picked file replaces any drawn signature; it is stored as-is, base64-encoded.
  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 80,
    );
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    setState(() => _savedBase64 = base64Encode(bytes));
  }

  /// Discards the drawn strokes and any saved or uploaded signature.
  void _clear() {
    setState(() {
      _strokes.clear();
      _savedBase64 = null;
    });
  }

  /// Whether a signature image has been drawn or uploaded.
  bool get _hasSignature => _savedBase64 != null;
  /// Whether both a signature and a non-blank signer name are present.
  bool get _canSave => _hasSignature && _nameCtrl.text.trim().isNotEmpty;

  /// Closes the sheet and returns the signature with the trimmed signer name; does nothing unless [_canSave].
  void _submit() {
    if (!_canSave) return;
    Navigator.pop(
      context,
      SignatureCaptureResult(
        base64Png: _savedBase64!,
        signedBy: _nameCtrl.text.trim(),
      ),
    );
  }

  /// Builds a small field label, with a brand-coloured asterisk when [required] is true.
  Widget _label(String text, bool isDark, {bool required = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text.rich(
        TextSpan(
          text: text,
          children: [
            if (required)
              const TextSpan(
                text: ' *',
                style: TextStyle(color: primaryColor),
              ),
          ],
        ),
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white70 : Colors.black54,
        ),
      ),
    );
  }

  /// Builds the overlay drawn on the pad: a signing line, caption and an empty-state prompt.
  ///
  /// These are display-only and are not part of the saved image.
  Widget _padHint(bool isDark) {
    final muted = isDark ? Colors.black38 : Colors.black26;
    return Stack(
      children: [
        // Signing line + caption (display only; not part of the saved image).
        Positioned(
          left: 20,
          right: 20,
          bottom: 40,
          child: Container(height: 1, color: Colors.black.withValues(alpha: 0.18)),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 14,
          child: Center(
            child: Text(
              'Sign above the line',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ),
        ),
        if (_strokes.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 30),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedSignature,
                    color: muted,
                    size: 30,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Sign here',
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Builds an outlined icon button; it is dimmed and inert when [onTap] is null.
  Widget _secondaryButton(
    String label,
    List<List<dynamic>> icon,
    VoidCallback? onTap, {
    Color? color,
    required bool isDark,
  }) {
    final enabled = onTap != null;
    final base = color ?? (isDark ? Colors.white70 : Colors.black87);
    final fg = enabled ? base : base.withValues(alpha: 0.35);
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: HugeIcon(icon: icon, color: fg, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      style: OutlinedButton.styleFrom(
        foregroundColor: fg,
        disabledForegroundColor: fg,
        side: BorderSide(
          color: enabled
              ? (color ?? (isDark ? Colors.white24 : Colors.black26))
              : (isDark ? Colors.white12 : Colors.black12),
        ),
        minimumSize: const Size.fromHeight(48),
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  /// Builds the sheet: name field, signature pad (or preview of the saved image), Upload/Clear buttons and Save.
  ///
  /// The pad height adapts to screen size and orientation, and a hint explains what is
  /// still missing while Save is disabled.
  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final borderColor = isDark ? Colors.white24 : Colors.black12;
    final media = MediaQuery.of(context);
    final landscape = media.orientation == Orientation.landscape;
    // Pad height follows the screen so it stays comfortable on small phones,
    // tablets and in landscape.
    final padHeight = landscape
        ? (media.size.height * 0.34).clamp(110.0, 190.0)
        : (media.size.height * 0.24).clamp(170.0, 260.0);
    final maxBody = media.size.height * (landscape ? 0.62 : 0.68);

    final canSave = _canSave;
    final hint = !_hasSignature && _nameCtrl.text.trim().isEmpty
        ? "Enter the customer's name and signature to continue."
        : !_hasSignature
            ? 'Please add the customer\'s signature.'
            : _nameCtrl.text.trim().isEmpty
                ? "Please enter the customer's name."
                : null;

    return TaskFormSheetShell(
      isDark: isDark,
      title: 'Customer Signature',
      subtitle: 'Confirms the work was completed',
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxBody),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('Signed by', isDark, required: true),
              TextField(
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                style: TextStyle(
                  fontSize: 15,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                decoration: InputDecoration(
                  hintText: "Customer's full name",
                  hintStyle: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedUser,
                      color: isDark ? Colors.white54 : Colors.black45,
                      size: 20,
                    ),
                  ),
                  prefixIconConstraints: const BoxConstraints(minWidth: 44),
                  filled: true,
                  fillColor: isDark
                      ? AppColors.inputFillDark
                      : AppColors.inputFillLight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 14,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: primaryColor, width: 1.5),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              _label('Signature', isDark, required: true),
              if (_hasSignature && _strokes.isEmpty)
                Container(
                  width: double.infinity,
                  height: padHeight,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor, width: 1.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: Image.memory(
                      base64Decode(_savedBase64!),
          frameBuilder: fadeInFrame,
                      fit: BoxFit.contain,
                    ),
                  ),
                )
              else
                RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: {
                    EagerPanGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          EagerPanGestureRecognizer
                        >(() => EagerPanGestureRecognizer(), (
                          EagerPanGestureRecognizer r,
                        ) {
                          r.onStart = (d) =>
                              setState(() => _strokes.add([d.localPosition]));
                          r.onUpdate = (d) => setState(
                            () => _strokes.last.add(d.localPosition),
                          );
                          r.onEnd = (_) => _saveDrawing();
                        }),
                  },
                  child: Container(
                    key: _canvasKey,
                    width: double.infinity,
                    height: padHeight,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: borderColor, width: 1.5),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: CustomPaint(
                        painter: SignaturePainter(
                          strokes: _strokes,
                          color: Colors.black87,
                        ),
                        child: _padHint(isDark),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _secondaryButton(
                      'Upload',
                      HugeIcons.strokeRoundedUpload01,
                      _pickImage,
                      isDark: isDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _secondaryButton(
                      'Clear',
                      HugeIcons.strokeRoundedDelete02,
                      (_hasSignature || _strokes.isNotEmpty) ? _clear : null,
                      color: primaryColor,
                      isDark: isDark,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: canSave ? _submit : null,
                  icon: HugeIcon(
                    icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                    color: canSave ? Colors.white : AppColors.buttonDisabledFg,
                    size: 20,
                  ),
                  label: const Text('Save Signature'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryColor,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: AppColors.buttonDisabledBg(isDark),
                    disabledForegroundColor: AppColors.buttonDisabledFg,
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                ),
              ),
              if (hint != null) ...[
                const SizedBox(height: 10),
                Center(
                  child: Text(
                    hint,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark ? Colors.white38 : Colors.black45,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
