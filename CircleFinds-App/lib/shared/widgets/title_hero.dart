import 'package:flutter/material.dart';

/// Wraps a product title in a [Hero] so it flies between two pages that
/// show it at different sizes (ProductDetailPage's heading and
/// WriteReviewPage's header). The default flight would just stretch one
/// page's text; this one re-lays the text out every frame with its style
/// blended between the two, so it grows or shrinks smoothly instead.
class TitleHero extends StatelessWidget {
  const TitleHero({
    super.key,
    required this.tag,
    required this.text,
    required this.style,
    required this.child,
  });

  final Object tag;
  final String text;
  final TextStyle? style;

  /// How this page shows the title (its own line limit, selection, …);
  /// only the flight itself is drawn from [text] and [style].
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: tag,
      flightShuttleBuilder: _buildShuttle,
      child: child,
    );
  }

  static Widget _buildShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final from = fromHeroContext.findAncestorWidgetOfExactType<TitleHero>()!;
    final to = toHeroContext.findAncestorWidgetOfExactType<TitleHero>()!;
    // The animation runs 0 → 1 toward the upper route on a push and back
    // 1 → 0 on a pop, so pick styles by route, not by from/to.
    final lower = direction == HeroFlightDirection.push ? from : to;
    final upper = direction == HeroFlightDirection.push ? to : from;
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) => OverflowBox(
          alignment: Alignment.topLeft,
          maxHeight: double.infinity,
          child: Text(
            upper.text,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle.lerp(lower.style, upper.style, animation.value),
          ),
        ),
      ),
    );
  }
}
