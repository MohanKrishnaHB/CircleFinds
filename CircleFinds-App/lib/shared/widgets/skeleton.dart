import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import 'community_product_card.dart';

/// Skeleton screens: grey shapes laid out like the content that's loading,
/// gently pulsing, shown in place of a spinner so the page keeps its shape
/// and the content drops into place when it arrives.
///
/// Every [Bone] under one [Skeleton] pulses in step. The ready-made
/// skeletons below each wrap themselves in a [Skeleton], and a [Skeleton]
/// inside another just joins the outer one's pulse.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, required this.child});

  final Widget child;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_SkeletonPulse.of(context) == null && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) return widget.child;
    return _SkeletonPulse(
      animation: CurvedAnimation(parent: controller, curve: Curves.easeInOut),
      child: widget.child,
    );
  }
}

class _SkeletonPulse extends InheritedWidget {
  const _SkeletonPulse({required this.animation, required super.child});

  final Animation<double> animation;

  static Animation<double>? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SkeletonPulse>()?.animation;

  @override
  bool updateShouldNotify(_SkeletonPulse oldWidget) => animation != oldWidget.animation;
}

/// One placeholder shape: a rounded bar, or a circle with [circle].
class Bone extends StatelessWidget {
  const Bone({super.key, this.width, required this.height, this.radius = 6, this.circle = false});

  /// A circle [size] across (avatars).
  const Bone.circle({super.key, required double size})
      : width = size,
        height = size,
        radius = 0,
        circle = true;

  final double? width;
  final double height;
  final double radius;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final animation = _SkeletonPulse.of(context);
    Widget box(Color color) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: color,
            shape: circle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: circle ? null : BorderRadius.circular(radius),
          ),
        );
    if (animation == null) return box(AppTheme.skeleton);
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) =>
          box(Color.lerp(AppTheme.skeleton, AppTheme.skeletonHighlight, animation.value)!),
    );
  }
}

/// A bar [fraction] of the available width.
class _Line extends StatelessWidget {
  const _Line(this.fraction, {this.height = 12});

  final double fraction;
  final double height;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: fraction,
        child: Bone(height: height),
      );
}

Widget _card({required Widget child, EdgeInsetsGeometry padding = const EdgeInsets.all(10)}) => Card(
      color: AppTheme.surface,
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(padding: padding, child: child),
    );

/// A product card: photo, rating pill, two title lines and the reviewer
/// line ([CommunityProductCard]) — or, with [button], the title and an
/// action button below it (search-result cards).
class ProductCardSkeleton extends StatelessWidget {
  const ProductCardSkeleton({super.key, this.button = false});

  final bool button;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const AspectRatio(aspectRatio: 1, child: Bone(height: double.infinity, radius: 12)),
            const SizedBox(height: 10),
            if (!button) ...[
              const Bone(width: 48, height: 22, radius: 999),
              const SizedBox(height: 10),
            ],
            const _Line(0.9, height: 13),
            const SizedBox(height: 6),
            const _Line(0.6, height: 13),
            const Spacer(),
            if (button)
              const Bone(height: 36, radius: 999)
            else
              const _Line(0.5, height: 11),
          ],
        ),
      ),
    );
  }
}

/// A grid of [ProductCardSkeleton]s, sized like the app's product grids.
class SliverProductGridSkeleton extends StatelessWidget {
  const SliverProductGridSkeleton({
    super.key,
    this.count = 6,
    this.padding = const EdgeInsets.all(16),
    this.extent = CommunityProductCard.gridExtent,
    this.button = false,
  });

  final int count;
  final EdgeInsetsGeometry padding;
  final double extent;
  final bool button;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: padding,
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: extent,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) => ProductCardSkeleton(button: button),
          childCount: count,
        ),
      ),
    );
  }
}

/// A person (or notification) row: avatar, two text lines and, with
/// [trailing], a button.
class PersonRowSkeleton extends StatelessWidget {
  const PersonRowSkeleton({super.key, this.trailing = true});

  final bool trailing;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            const Bone.circle(size: 44),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Line(0.55, height: 13),
                  SizedBox(height: 8),
                  _Line(0.35, height: 11),
                ],
              ),
            ),
            if (trailing) ...[
              const SizedBox(width: 12),
              const Bone(width: 88, height: 32, radius: 999),
            ],
          ],
        ),
      ),
    );
  }
}

/// A page-filling list of [PersonRowSkeleton]s.
class PersonListSkeleton extends StatelessWidget {
  const PersonListSkeleton({super.key, this.count = 8, this.trailing = true});

  final int count;
  final bool trailing;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: ListView.separated(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (_, _) => PersonRowSkeleton(trailing: trailing),
      ),
    );
  }
}

/// A "looking for a review" card: who's asking, what, and the button.
class SeekCardSkeleton extends StatelessWidget {
  const SeekCardSkeleton({super.key});

  /// Matches the real seek card.
  static const height = 146.0;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: SizedBox(
        height: height,
        child: _card(
          padding: const EdgeInsets.all(14),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Line(0.7, height: 11),
              SizedBox(height: 14),
              _Line(0.85, height: 15),
              SizedBox(height: 6),
              _Line(0.5, height: 15),
              Spacer(),
              Bone(height: 30, radius: 999),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two columns of [SeekCardSkeleton]s (the Seek Requests page).
class SeekGridSkeleton extends StatelessWidget {
  const SeekGridSkeleton({super.key, this.count = 8});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: SeekCardSkeleton.height,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: count,
        itemBuilder: (_, _) => const SeekCardSkeleton(),
      ),
    );
  }
}

/// Lines of paragraph text (AI summary, reviews).
class TextLinesSkeleton extends StatelessWidget {
  const TextLinesSkeleton({super.key, this.lines = 4});

  final int lines;

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < lines; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _Line(i == lines - 1 ? 0.55 : (i.isEven ? 1 : 0.9), height: 12),
          ],
        ],
      ),
    );
  }
}

/// Everything on the product page below its photo: title, store link,
/// rating, the tabs and a couple of reviews.
class ProductDetailSkeleton extends StatelessWidget {
  const ProductDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    Widget review() => Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.secondaryBackground,
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Bone.circle(size: 28),
                  SizedBox(width: 10),
                  Expanded(child: _Line(0.4, height: 13)),
                ],
              ),
              SizedBox(height: 12),
              _Line(0.35, height: 11),
              SizedBox(height: 10),
              _Line(0.95, height: 12),
              SizedBox(height: 6),
              _Line(0.7, height: 12),
            ],
          ),
        );
    return Skeleton(
      child: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Line(0.95, height: 16),
            const SizedBox(height: 8),
            const _Line(0.6, height: 16),
            const SizedBox(height: 14),
            const Center(child: Bone(width: 120, height: 12)),
            const SizedBox(height: 16),
            const Row(
              children: [
                Bone(width: 140, height: 16),
                Spacer(),
                Bone(width: 110, height: 32, radius: 999),
              ],
            ),
            const SizedBox(height: 22),
            const Row(
              children: [
                Expanded(child: Center(child: Bone(width: 110, height: 14))),
                Expanded(child: Center(child: Bone(width: 90, height: 14))),
              ],
            ),
            const SizedBox(height: 24),
            review(),
            const SizedBox(height: 12),
            review(),
          ],
        ),
      ),
    );
  }
}

/// A profile: avatar and counts, name and username, the button, the tabs
/// and the first cards of the grid.
class ProfileSkeleton extends StatelessWidget {
  const ProfileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    Widget stat() => const Column(
          children: [
            Bone(width: 28, height: 16),
            SizedBox(height: 6),
            Bone(width: 52, height: 11),
          ],
        );
    return Skeleton(
      child: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(16),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Bone.circle(size: 80),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [stat(), stat(), stat()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _Line(0.5, height: 15),
                            SizedBox(height: 8),
                            _Line(0.35, height: 11),
                          ],
                        ),
                      ),
                      Bone(width: 110, height: 36, radius: 999),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Row(
                    children: [
                      Expanded(child: Center(child: Bone(width: 80, height: 14))),
                      Expanded(child: Center(child: Bone(width: 60, height: 14))),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SliverProductGridSkeleton(
            count: 4,
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
          ),
        ],
      ),
    );
  }
}
