import 'package:flutter/material.dart';
import '../../../core/const/app_colors.dart';

/// Standalone checkbox matching the design spec.
///
/// [value]      bool  → checked/unchecked; pass null for indeterminate.
/// [onChanged]  null  → disabled state (greyed out, non-interactive).
/// [size]       box size in logical pixels (default 22).
/// [radius]     corner radius (default 6).
class MoboCheckbox extends StatefulWidget {
  final bool? value;
  final ValueChanged<bool>? onChanged;
  final double size;
  final double radius;

  /// Override the greyed-out disabled look with these colors instead —
  /// for screens where a checkbox is locked (onChanged: null) but must
  /// still read as "checked" rather than "disabled" (e.g. the currently
  /// active item in a selection list).
  final Color? disabledBorderColor;
  final Color? disabledFillColor;

  /// Border color to use while unchecked (and enabled) instead of the
  /// default `AppColors.primary` — for lists that use a neutral/muted
  /// border until checked rather than always showing the primary color.
  final Color? uncheckedBorderColor;
  /// Width of the box outline in logical pixels.
  final double borderWidth;

  const MoboCheckbox({
    super.key,
    required this.value,
    required this.onChanged,
    this.size = 22,
    this.radius = 6,
    this.disabledBorderColor,
    this.disabledFillColor,
    this.uncheckedBorderColor,
    this.borderWidth = 1.8,
  });

  @override
  State<MoboCheckbox> createState() => _MoboCheckboxState();
}

/// State for [MoboCheckbox]; tracks hover and animates the check mark.
class _MoboCheckboxState extends State<MoboCheckbox>
    with SingleTickerProviderStateMixin {
  /// Whether a mouse pointer is over the box (tints an unchecked box on desktop/web).
  bool _hovering = false;
  /// Drives the check mark; 1.0 when checked, 0.0 otherwise.
  late final AnimationController _ctrl;
  /// Overshooting scale curve applied to the check icon.
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 130),
      value: (widget.value == true) ? 1.0 : 0.0,
    );
    _scale = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack);
  }

  /// Animates the check mark in when [MoboCheckbox.value] becomes true, and out otherwise.
  @override
  void didUpdateWidget(MoboCheckbox old) {
    super.didUpdateWidget(old);
    if (widget.value == true) {
      _ctrl.forward();
    } else {
      _ctrl.reverse();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  /// Outline colour: the disabled override when disabled, the unchecked override while unchecked, otherwise the brand colour.
  Color get _borderColor {
    if (widget.onChanged == null) {
      return widget.disabledBorderColor ?? Colors.grey.shade400;
    }
    if (widget.value != true && widget.uncheckedBorderColor != null) {
      return widget.uncheckedBorderColor!;
    }
    return AppColors.primary;
  }

  /// Fill colour: brand colour when checked or indeterminate, a light tint on hover, otherwise transparent.
  ///
  /// When disabled, an unchecked box stays transparent and others use the disabled fill.
  Color get _fillColor {
    if (widget.onChanged == null) {
      if (widget.value == false) return Colors.transparent;
      return widget.disabledFillColor ?? Colors.grey.shade300;
    }
    if (widget.value == true || widget.value == null) {
      return AppColors.primary;
    }
    if (_hovering) return AppColors.primary.withValues(alpha: 0.10);
    return Colors.transparent;
  }

  /// Builds the box; tapping reports the inverted state (an indeterminate box becomes checked).
  @override
  Widget build(BuildContext context) {
    final isDisabled = widget.onChanged == null;

    return MouseRegion(
      cursor: isDisabled
          ? SystemMouseCursors.forbidden
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isDisabled
            ? null
            : () => widget.onChanged!(widget.value != true),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeInOut,
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(color: _borderColor, width: widget.borderWidth),
            color: _fillColor,
          ),
          child: widget.value == null
              ? Icon(Icons.remove_rounded,
                  size: widget.size * 0.65, color: Colors.white)
              : ScaleTransition(
                  scale: _scale,
                  child: Icon(Icons.check_rounded,
                      size: widget.size * 0.65, color: Colors.white),
                ),
        ),
      ),
    );
  }
}
