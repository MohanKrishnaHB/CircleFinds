import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Pieces of the search-first layout shared by the Add Review and Ask
/// Review pages: people arrive there knowing the product they mean, so the
/// page leads with search (like a store's search bar) instead of a feed to
/// scroll through.

/// A line under the page's question (its app bar title, e.g. "What do you
/// want to review?") saying what the search covers, so it's clear it works
/// like a store's own.
class ProductSearchHeading extends StatelessWidget {
  const ProductSearchHeading({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        runSpacing: 4,
        children: [
          Text(
            'Search any product, just like on',
            style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
          ),
          const _StoreBadge('Amazon'),
          Text('or', style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText)),
          const _StoreBadge('Flipkart'),
        ],
      ),
    );
  }
}

class _StoreBadge extends StatelessWidget {
  const _StoreBadge(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.alternate),
      ),
      child: Text(
        name,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: AppTheme.primaryText,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}

/// Cycles the search field's placeholder through example searches every
/// few seconds — showing by example that any product works.
class RotatingSearchHint extends StatefulWidget {
  const RotatingSearchHint({super.key, required this.builder});

  final Widget Function(BuildContext context, String hint) builder;

  static const hints = [
    'Search any product or paste a link',
    'Try "boAt Airdopes"',
    'Try "Prestige mixer grinder"',
    'Try "sunscreen SPF 50"',
    'Try "running shoes"',
  ];

  @override
  State<RotatingSearchHint> createState() => _RotatingSearchHintState();
}

class _RotatingSearchHintState extends State<RotatingSearchHint> {
  int _index = 0;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) setState(() => _index = (_index + 1) % RotatingSearchHint.hints.length);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, RotatingSearchHint.hints[_index]);
}

/// Keeps the search field stuck to the top while the products below
/// scroll, so searching is always one tap away.
class SliverPinnedSearchBar extends StatelessWidget {
  const SliverPinnedSearchBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SliverPersistentHeader(
      pinned: true,
      delegate: _PinnedSearchDelegate(
        child: child,
        background: Theme.of(context).scaffoldBackgroundColor,
      ),
    );
  }
}

class _PinnedSearchDelegate extends SliverPersistentHeaderDelegate {
  _PinnedSearchDelegate({required this.child, required this.background});

  final Widget child;
  final Color background;

  static const _height = 66.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return ColoredBox(
      color: background,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Align(alignment: Alignment.center, child: child),
      ),
    );
  }

  @override
  bool shouldRebuild(_PinnedSearchDelegate oldDelegate) => true;
}

/// One-tap example searches under the field, for when typing the first
/// word is the hard part.
class QuickSearchChips extends StatelessWidget {
  const QuickSearchChips({super.key, required this.onSelected});

  final ValueChanged<String> onSelected;

  static const _queries = [
    'Earphones',
    'Smartphones',
    'Mixer grinder',
    'Sunscreen',
    'Running shoes',
    'Air fryer',
    'Smartwatch',
    'Backpack',
  ];

  @override
  Widget build(BuildContext context) {
    // Small and muted, so the search box above stays the page's focus.
    return SizedBox(
      height: 28,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _queries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) => ActionChip(
          avatar: Icon(Icons.search, size: 13, color: AppTheme.secondaryText),
          label: Text(_queries[index]),
          labelStyle: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: AppTheme.secondaryText,
              ),
          labelPadding: const EdgeInsets.only(right: 4),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          onPressed: () => onSelected(_queries[index]),
          shape: const StadiumBorder(),
          visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

/// One step in [HowItWorksSteps].
typedef HowItWorksStep = ({IconData icon, String title, String detail});

/// What the page shows before any search: [title] and numbered [steps]
/// walking through the page's flow, so it's clear what to do first.
class HowItWorksSteps extends StatelessWidget {
  const HowItWorksSteps({super.key, required this.title, required this.steps});

  final String title;
  final List<HowItWorksStep> steps;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        decoration: BoxDecoration(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.secondaryBackground),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: textTheme.titleMedium?.copyWith(
                color: AppTheme.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 14),
            for (final (index, step) in steps.indexed)
              _StepRow(
                number: index + 1,
                step: step,
                isLast: index == steps.length - 1,
              ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.number, required this.step, required this.isLast});

  final int number;
  final HowItWorksStep step;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    // The number badges are joined by a thin line, so the steps read as
    // one path from top to bottom.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              // Muted rather than brand-colored: the search box above is
              // the page's one focus point.
              CircleAvatar(
                radius: 12,
                backgroundColor: AppTheme.secondaryBackground,
                child: Text(
                  '$number',
                  style: textTheme.labelSmall?.copyWith(
                    color: AppTheme.secondaryText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: AppTheme.secondaryBackground,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3, bottom: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(step.icon, size: 18, color: AppTheme.secondaryText),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          step.title,
                          style: textTheme.bodyLarge?.copyWith(
                            color: AppTheme.primaryText,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    step.detail,
                    style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
