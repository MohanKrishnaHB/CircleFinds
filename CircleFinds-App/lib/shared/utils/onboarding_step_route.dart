import 'package:flutter/material.dart';

/// Route for moving between onboarding steps with pushReplacement /
/// pushAndRemoveUntil — the new step fades in while sliding a short way in
/// from the side it's "coming from": the right going forward, the left
/// when [backward] (a step's Back button). A plain MaterialPageRoute always
/// slides in from the right, so going back a step looked like going forward.
/// There's nothing left behind to swipe back to after a replace, so losing
/// iOS's back-swipe here costs nothing.
class OnboardingStepRoute<T> extends PageRouteBuilder<T> {
  OnboardingStepRoute({required WidgetBuilder builder, bool backward = false})
    : super(
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (context, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(backward ? -0.25 : 0.25, 0),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      );
}
