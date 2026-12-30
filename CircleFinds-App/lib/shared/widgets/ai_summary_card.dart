import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// The colors of AI-written content: a blue → purple → pink sweep, so it
/// reads as different from people's own reviews at a glance.
const aiGradientColors = [
  Color(0xFF4285F4),
  Color(0xFF9B72CB),
  Color(0xFFD96570),
  Color(0xFF9B72CB),
  Color(0xFF4285F4),
];

/// A card for AI-written content, set apart from the review cards around
/// it by a gradient border that slowly circles the card (held still when
/// the system asks for reduced motion).
class AiSummaryCard extends StatefulWidget {
  const AiSummaryCard({super.key, required this.child});

  final Widget child;

  @override
  State<AiSummaryCard> createState() => _AiSummaryCardState();
}

class _AiSummaryCardState extends State<AiSummaryCard> with SingleTickerProviderStateMixin {
  static const _radius = 12.0;
  static const _borderWidth = 1.5;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inner = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(_radius - _borderWidth),
      ),
      child: widget.child,
    );
    return AnimatedBuilder(
      animation: _controller,
      child: inner,
      builder: (context, child) => Container(
        padding: const EdgeInsets.all(_borderWidth),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(_radius),
          gradient: SweepGradient(
            colors: aiGradientColors,
            transform: GradientRotation(_controller.value * 2 * math.pi),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// The sparkle that marks AI-written content, filled with [aiGradientColors].
class AiSparkleIcon extends StatelessWidget {
  const AiSparkleIcon({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF4285F4), Color(0xFF9B72CB), Color(0xFFD96570)],
      ).createShader(bounds),
      child: Icon(Icons.auto_awesome, size: size),
    );
  }
}
