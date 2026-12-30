import 'package:flutter/material.dart';

/// Cross-fades a button between its states ("Ask" → "Asked ✓", "Follow" →
/// "Requested", idle → spinner) with a slight pop, so a tap visibly lands
/// instead of the label just snapping over. [stateKey] must change whenever
/// the state does — that's what triggers the transition.
class StateSwap extends StatelessWidget {
  const StateSwap({super.key, required this.stateKey, required this.child});

  final Object stateKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.85, end: 1).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
          ),
          child: child,
        ),
      ),
      // Passthrough (not AnimatedSwitcher's default loose Stack) so a button
      // in a full-width or fixed-size slot still fills it.
      layoutBuilder: (current, previous) => Stack(
        fit: StackFit.passthrough,
        alignment: Alignment.center,
        children: [...previous, ?current],
      ),
      child: KeyedSubtree(key: ValueKey(stateKey), child: child),
    );
  }
}
