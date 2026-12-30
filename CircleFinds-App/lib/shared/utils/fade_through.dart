import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// The fade-through used between bottom tabs (AppShell) and when opening a
/// product page or Search: incoming content waits for the outgoing content
/// to mostly fade, then fades in while settling up from a slight
/// scale-down. Applied to an outgoing child (reverse animation), the same
/// curve fades it out over the first part of the transition.
Widget fadeThroughTransition(Animation<double> animation, Widget child) {
  final curved = CurvedAnimation(
    parent: animation,
    curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
  );
  return FadeTransition(
    opacity: curved,
    child: ScaleTransition(
      scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
      child: child,
    ),
  );
}

/// Page route that opens and closes with a cross-fade (plus the same slight
/// scale-up as [fadeThroughTransition]) instead of the platform's side
/// slide, while keeping iOS's edge-swipe back. Used for ProductDetailPage
/// and SearchPage, whose header photo / search field Hero-flies in over the
/// top of it.
///
/// The incoming page fades in straight over the one underneath from the
/// first frame — not after fading that one out to a blank background,
/// which flashed an empty screen behind the flying photo.
///
/// For the swipe, this reuses Cupertino's own back-gesture handling and
/// page slide, fed a still animation normally and the real one only while
/// a back-swipe is in progress — transitions rebuild every frame, so it
/// switches over the moment a drag starts. The widget tree has the same
/// shape either way, so the page keeps its state across the switch.
class FadeThroughRoute<T> extends PageRoute<T> {
  FadeThroughRoute({required this.builder, super.settings});

  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final swiping = popGestureInProgress;
    final fade = swiping ? kAlwaysCompleteAnimation : animation;
    final curved = CurvedAnimation(parent: fade, curve: Curves.easeOutCubic);
    final faded = FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
        child: child,
      ),
    );
    if (Theme.of(context).platform != TargetPlatform.iOS) return faded;
    return CupertinoRouteTransitionMixin.buildPageTransitions<T>(
      this,
      context,
      swiping ? animation : kAlwaysCompleteAnimation,
      kAlwaysDismissedAnimation,
      faded,
    );
  }
}
