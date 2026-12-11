import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class HighlightPulser extends StatefulWidget {
  final Widget child;
  final bool isHighlighted;
  final Color highlightColor;
  final int pulseTrigger;

  const HighlightPulser({
    super.key,
    required this.child,
    this.isHighlighted = false,
    required this.highlightColor,
    this.pulseTrigger = 0,
  });

  @override
  State<HighlightPulser> createState() => _HighlightPulserState();
}

class _HighlightPulserState extends State<HighlightPulser>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Color?> _colorAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    _colorAnim = TweenSequence<Color?>([
      TweenSequenceItem(
        tween: ColorTween(
          begin: Colors.transparent,
          end: widget.highlightColor,
        ),
        weight: 1,
      ),
      TweenSequenceItem(
        tween: ColorTween(
          begin: widget.highlightColor,
          end: widget.highlightColor,
        ),
        weight: 5,
      ),
      TweenSequenceItem(
        tween: ColorTween(
          begin: widget.highlightColor,
          end: Colors.transparent,
        ),
        weight: 4,
      ),
    ]).animate(_controller);

    if (widget.isHighlighted) _controller.forward();
  }

  @override
  void didUpdateWidget(HighlightPulser oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.isHighlighted && !oldWidget.isHighlighted) ||
        (widget.isHighlighted &&
            widget.pulseTrigger != oldWidget.pulseTrigger)) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        // Damped horizontal wiggle over the first 35% of the animation
        final wigglePhase = (t / 0.35).clamp(0.0, 1.0);
        final dx = t > 0 && t < 0.35
            ? math.sin(wigglePhase * math.pi * 6) * (1.0 - wigglePhase) * 8.0
            : 0.0;
        // Subtle scale pop during the wiggle
        final scale = t > 0 && t < 0.35
            ? 1.0 + math.sin(wigglePhase * math.pi) * 0.025
            : 1.0;

        return Transform.translate(
          offset: Offset(dx, 0),
          child: Transform.scale(
            scale: scale,
            child: Container(
              decoration: BoxDecoration(
                color: _colorAnim.value,
                borderRadius: BorderRadius.circular(14),
              ),
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}
