import 'package:flutter/material.dart';

/// The app's standard motion: short, eased, never flashy. Durations and
/// curves live here so every screen moves the same way.
class Motion {
  const Motion._();

  static const Duration quick = Duration(milliseconds: 180);
  static const Duration standard = Duration(milliseconds: 280);
  static const Duration slow = Duration(milliseconds: 420);
  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;

  /// Respect the system "remove animations" setting.
  static bool reduced(BuildContext context) =>
      MediaQuery.of(context).disableAnimations;
}

/// Fades and slides a list item in. Only the first screenful ([maxAnimated]
/// items) animate, staggered a little; items further down appear normally,
/// so scrolling back through a long list never replays the animation.
class FadeSlideIn extends StatefulWidget {
  final Widget child;
  final int index;
  final int maxAnimated;
  final Duration stagger;
  final double offset;

  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.maxAnimated = 8,
    this.stagger = const Duration(milliseconds: 45),
    this.offset = 14,
  });

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  // Created only for items that actually animate: building a controller for
  // the others would also have it created (late) during dispose.
  AnimationController? _c;
  Animation<double>? _curve;

  @override
  void initState() {
    super.initState();
    if (widget.index < widget.maxAnimated) {
      final c = AnimationController(vsync: this, duration: Motion.slow);
      _c = c;
      _curve = CurvedAnimation(parent: c, curve: Motion.enter);
      Future.delayed(widget.stagger * widget.index, () {
        if (mounted) c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = _curve;
    if (curve == null || Motion.reduced(context)) return widget.child;
    return AnimatedBuilder(
      animation: curve,
      child: widget.child,
      builder: (_, child) => Opacity(
        opacity: curve.value,
        child: Transform.translate(
          offset: Offset(0, (1 - curve.value) * widget.offset),
          child: child,
        ),
      ),
    );
  }
}

/// Gives a tappable card a soft "press" (a slight shrink while the finger is
/// down). It only listens to pointer events, so the child's own tap / ripple
/// handling is untouched.
class PressableScale extends StatefulWidget {
  final Widget child;
  final double scale;
  const PressableScale({super.key, required this.child, this.scale = 0.975});

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _set(true),
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Smoothly swaps between states (loading -> content -> empty, ...) with a
/// short cross-fade; give each state its own [stateKey].
class SmoothSwitcher extends StatelessWidget {
  final Object stateKey;
  final Widget child;
  final Duration duration;
  const SmoothSwitcher({
    super.key,
    required this.stateKey,
    required this.child,
    this.duration = Motion.standard,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.exit,
      // Pass the parent's constraints straight through, so the new content
      // is laid out exactly as it was before the switcher was added.
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}

/// Animates its own height and cross-fades content when it changes -- for
/// cards that appear, disappear or change shape in place.
class SmoothSize extends StatelessWidget {
  final Widget child;
  final Object? stateKey;
  const SmoothSize({super.key, required this.child, this.stateKey});

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: Motion.standard,
      curve: Motion.enter,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: Motion.standard,
        switchInCurve: Motion.enter,
        switchOutCurve: Motion.exit,
        child: KeyedSubtree(key: ValueKey(stateKey ?? 'x'), child: child),
      ),
    );
  }
}

/// `frameBuilder` for `Image.memory` / `Image.file`: fades the picture in
/// once its first frame is ready, instead of popping in.
Widget fadeInFrame(
  BuildContext context,
  Widget child,
  int? frame,
  bool wasSynchronouslyLoaded,
) {
  if (wasSynchronouslyLoaded) return child;
  return AnimatedOpacity(
    opacity: frame == null ? 0 : 1,
    duration: Motion.standard,
    curve: Motion.enter,
    child: child,
  );
}

/// Counts a whole number up to [value] (and between later values) -- for
/// dashboard figures.
class AnimatedCount extends StatelessWidget {
  final int value;
  final TextStyle? style;
  const AnimatedCount({super.key, required this.value, this.style});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: 0, end: value),
      duration: Motion.slow,
      curve: Motion.enter,
      builder: (_, v, _) => Text('$v', style: style),
    );
  }
}
