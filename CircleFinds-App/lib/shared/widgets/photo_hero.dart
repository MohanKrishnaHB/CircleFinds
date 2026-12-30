import 'package:flutter/material.dart';

/// Wraps a product photo in a [Hero] when [tag] is set, so it flies between
/// a product card and ProductDetailPage's header. Tags come from the card's
/// own identity (review id, product id, …) — the same product can show up
/// twice on one screen, and duplicate tags within a route aren't allowed.
class PhotoHero extends StatelessWidget {
  const PhotoHero({super.key, required this.tag, required this.child});

  final String? tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tag = this.tag;
    return tag == null ? child : Hero(tag: tag, child: child);
  }
}
