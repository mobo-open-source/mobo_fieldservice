import 'package:flutter/material.dart';

/// The app's standard motion: short, eased, never flashy. Durations and
/// curves live here so every screen moves the same way.
class Motion {
  const Motion._();

  /// Short duration for small feedback such as presses (180 ms).
  static const Duration quick = Duration(milliseconds: 180);
  /// Default duration for state changes and cross-fades (280 ms).
  static const Duration standard = Duration(milliseconds: 280);
  /// Longer duration for entrances and count-ups (420 ms).
  static const Duration slow = Duration(milliseconds: 420);
  /// Curve for things appearing or growing.
  static const Curve enter = Curves.easeOutCubic;
  /// Curve for things disappearing or shrinking.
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
  /// Position of the item in its list; drives the stagger delay.
  final int index;
  /// Items at or beyond this index skip the animation.
  final int maxAnimated;
  /// Extra delay per item index before its animation starts.
  final Duration stagger;
  /// Distance in logical pixels the item slides up from.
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

/// State for [FadeSlideIn]; owns the animation only for items that animate.
class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  // Created only for items that actually animate: building a controller for
  // the others would also have it created (late) during dispose.
  /// Animation controller; null when the item does not animate.
  AnimationController? _c;
  /// Eased progress of [_c]; null when the item does not animate.
  Animation<double>? _curve;

  /// Starts the staggered entrance animation for items within [FadeSlideIn.maxAnimated].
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

  /// Disposes the controller if one was created.
  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  /// Returns the child unchanged when it does not animate or animations are
  /// reduced; otherwise fades and slides it according to the animation.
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
  /// Scale applied while pressed.
  final double scale;
  const PressableScale({super.key, required this.child, this.scale = 0.975});

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

/// State for [PressableScale]; tracks whether a pointer is down.
class _PressableScaleState extends State<PressableScale> {
  /// Whether a pointer is currently pressed on the child.
  bool _down = false;

  /// Updates [_down] and rebuilds if it changed.
  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  /// Builds the child wrapped in a pointer listener and an animated scale.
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
  /// Identifies the current state; changing it triggers the cross-fade.
  final Object stateKey;
  final Widget child;
  /// Length of the cross-fade.
  final Duration duration;
  const SmoothSwitcher({
    super.key,
    required this.stateKey,
    required this.child,
    this.duration = Motion.standard,
  });

  /// Builds an [AnimatedSwitcher] keyed by [stateKey] that passes the parent's
  /// constraints through.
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
  /// Optional key identifying the content; changing it cross-fades the content.
  final Object? stateKey;
  const SmoothSize({super.key, required this.child, this.stateKey});

  /// Builds an animated-size wrapper around a cross-fading switcher.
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
  /// Target number to count up to.
  final int value;
  /// Text style of the number.
  final TextStyle? style;
  const AnimatedCount({super.key, required this.value, this.style});

  /// Builds a text that animates from the previous value (initially 0) to [value].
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
