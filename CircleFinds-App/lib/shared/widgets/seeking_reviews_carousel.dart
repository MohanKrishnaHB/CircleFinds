import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/seek_item.dart';
import 'product_photo.dart';
import 'see_all_card.dart';
import 'skeleton.dart';

class SeekingReviewsCarousel extends StatelessWidget {
  const SeekingReviewsCarousel({
    super.key,
    required this.seeks,
    this.onAddReview,
    this.onCardTap,
    this.gridLayout = false,
    this.listLayout = false,
    this.title = 'Friends asking for reviews',
    this.subtitle,
    this.showHeader = true,
    this.onSeeAll,
    this.showSeeAllCard = false,
    this.gridPadding = const EdgeInsets.fromLTRB(16, 0, 16, 8),
    this.actionLabel,
    this.actionDone,
    this.onMore,
    this.showAsker = true,
  });

  final List<SeekItem> seeks;
  final ValueChanged<SeekItem>? onAddReview;

  /// Optional — tapping the card body (image/text, not the button) instead
  /// just opens the matched product's page, without expanding the review
  /// form. Only meaningful for seeks with a matched product.
  final ValueChanged<SeekItem>? onCardTap;

  /// false (default, home feed): today's horizontally-scrolling row of
  /// fixed-width cards. true (Add Review page): a 2-column grid instead.
  final bool gridLayout;

  /// true (Home, Add Review): one full-width row per ask, naming the
  /// product, instead of the row of cards or the [gridLayout] grid.
  final bool listLayout;

  final String title;

  /// null (default) shows no subtext under the title — pass one explicitly
  /// where it adds something the title doesn't already say (e.g. the
  /// onboarding review-prompts page).
  final String? subtitle;

  /// false hides the title/subtitle header entirely — used where the
  /// carousel is embedded on a page that already has its own AppBar title
  /// saying the same thing (e.g. SeekRequestsPage).
  final bool showHeader;

  /// Optional Instagram-style "See All" link at the trailing end of the
  /// title row, for a truncated preview (e.g. the home feed) that links to
  /// the full list.
  final VoidCallback? onSeeAll;

  /// Also ends the horizontal row with an arrow "See all" card (calling
  /// [onSeeAll]) — for when the row is a preview with more behind it.
  final bool showSeeAllCard;

  /// Padding around the [gridLayout] grid — zero horizontally where the
  /// host page already insets its content (e.g. a user profile).
  final EdgeInsetsGeometry gridPadding;

  /// The card button's label for each seek — "Add a review" when null.
  final String Function(SeekItem seek)? actionLabel;

  /// Whether a seek's button action is already done (e.g. you're already
  /// asking too), which tints the button.
  final bool Function(SeekItem seek)? actionDone;

  /// Shows a ⋮ on each card (not [listLayout] rows) — your own asks'
  /// update and delete.
  final ValueChanged<SeekItem>? onMore;

  /// false: the [gridLayout] cards leave out who's asking — on a profile,
  /// where every ask is that person's — and lead with the product's photo
  /// and title instead.
  final bool showAsker;

  Widget _card(SeekItem seek, {double? width = _SeekCard.defaultWidth}) => _SeekCard(
        seek: seek,
        onAddReview: () => onAddReview?.call(seek),
        onCardTap: onCardTap == null ? null : () => onCardTap!(seek),
        actionLabel: actionLabel?.call(seek) ?? 'Add a review',
        actionDone: actionDone?.call(seek) ?? false,
        onMore: onMore == null ? null : () => onMore!(seek),
        width: width,
      );

  @override
  Widget build(BuildContext context) {
    if (seeks.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: AppTheme.primaryText,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (onSeeAll != null)
                        TextButton(
                          onPressed: onSeeAll,
                          style: TextButton.styleFrom(
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                          ),
                          child: const Text('See All'),
                        ),
                    ],
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.secondaryText,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (listLayout)
            Padding(
              padding: gridPadding,
              child: Column(
                children: [
                  for (var i = 0; i < seeks.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    SeekRow(
                      seek: seeks[i],
                      onAction: () => onAddReview?.call(seeks[i]),
                      onTap: onCardTap == null ? null : () => onCardTap!(seeks[i]),
                      actionLabel: actionLabel?.call(seeks[i]) ?? 'Add Review',
                      actionDone: actionDone?.call(seeks[i]) ?? false,
                    ),
                  ],
                ],
              ),
            )
          else if (gridLayout)
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: gridPadding,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisExtent: showAsker ? _SeekCard.height : _ProductAskCard.height,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: seeks.length,
              itemBuilder: (context, i) => showAsker
                  ? _card(seeks[i], width: null)
                  : _ProductAskCard(
                      seek: seeks[i],
                      onAction: () => onAddReview?.call(seeks[i]),
                      onTap: onCardTap == null ? null : () => onCardTap!(seeks[i]),
                      actionLabel: actionLabel?.call(seeks[i]) ?? 'Add a review',
                      actionDone: actionDone?.call(seeks[i]) ?? false,
                      onMore: onMore == null ? null : () => onMore!(seeks[i]),
                    ),
            )
          else
            // A Row sizes its own height to its tallest child by construction —
            // unlike a fixed-height SizedBox wrapping a horizontal ListView,
            // there is no height to guess or get wrong here. _SeekCard itself
            // now carries a fixed height (see _SeekCard.height), so every card
            // in the row is the same height regardless of content.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < seeks.length; i++) ...[
                    if (i > 0) const SizedBox(width: 12),
                    _card(seeks[i]),
                  ],
                  if (showSeeAllCard && onSeeAll != null) ...[
                    const SizedBox(width: 12),
                    SeeAllCard(onTap: onSeeAll!, height: _SeekCard.height),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SeekCard extends StatelessWidget {
  const _SeekCard({
    required this.seek,
    required this.onAddReview,
    this.onCardTap,
    required this.actionLabel,
    this.actionDone = false,
    this.onMore,
    this.width = defaultWidth,
  });

  static const double defaultWidth = 198;

  final SeekItem seek;
  final VoidCallback onAddReview;
  final VoidCallback? onCardTap;
  final String actionLabel;
  final bool actionDone;
  final VoidCallback? onMore;

  /// null means "fill whatever width the parent (e.g. a grid column) gives
  /// it"; 198 is the fixed width used in the horizontal-scroll layout.
  final double? width;

  // Fixed height sized for the worst case (2-line identity text + 2-line
  // query text). Both text blocks below are wrapped in a SizedBox reserving
  // that worst-case height regardless of how many lines they actually need,
  // so the "Add a review" button always lands at the exact same y across
  // every card in a row/grid — a card with 1-line text doesn't get a taller
  // button-free gap above the button than a card with 2-line text.
  static const double _identityBlockHeight =
      31.2; // bodySmall (12) * 1.3 * 2 lines
  static const double _queryBlockHeight =
      41.6; // titleMedium (16) * 1.3 * 2 lines
  static const double height = 146;

  @override
  Widget build(BuildContext context) {
    // A linked product shows just its photo — larger, filling the space the
    // title would take; its name is a tap away on its page.
    final photo = seek.matchedProductPhoto ?? '';
    final showsPhoto = seek.matchedProductId != null && photo.isNotEmpty;
    const photoSize = _identityBlockHeight + 6 + _queryBlockHeight;
    final identityStyle = Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText, height: 1.3);
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onCardTap,
        child: Container(
          width: width,
          height: height,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showsPhoto) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.network(
                        photo,
                        width: photoSize,
                        height: photoSize,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const SizedBox(width: photoSize, height: photoSize),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Own full-width line (not sharing a row with an avatar) so the
                        // identity text has room to render without truncating.
                        SizedBox(
                          height: showsPhoto ? photoSize : _identityBlockHeight,
                          child: Text.rich(
                            TextSpan(
                              style: identityStyle,
                              children: _askerSpans(seek, identityStyle),
                            ),
                            maxLines: showsPhoto ? 4 : 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (!showsPhoto) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          height: _queryBlockHeight,
                          child: Text(
                            seek.queryText,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.primaryText,
                                  height: 1.3,
                                ),
                          ),
                        ),
                        ],
                      ],
                    ),
                  ),
                  if (onMore != null)
                    // Tucked into the corner: a full-size button would
                    // squeeze the text beside it.
                    Transform.translate(
                      offset: const Offset(8, -8),
                      child: IconButton(
                        icon: const Icon(Icons.more_vert, size: 20),
                        tooltip: 'More options',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                        color: AppTheme.secondaryText,
                        onPressed: onMore,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: onAddReview,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: const BorderSide(color: AppTheme.primary, width: 1.5),
                    backgroundColor: actionDone ? AppTheme.alternate : null,
                    textStyle: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: Text(actionLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// An ask on its asker's profile, where who's asking goes without saying:
/// the product's photo on top and its title below — or, for a plain text
/// ask with no product, what was asked for in the photo's place.
class _ProductAskCard extends StatelessWidget {
  const _ProductAskCard({
    required this.seek,
    required this.onAction,
    this.onTap,
    required this.actionLabel,
    this.actionDone = false,
    this.onMore,
  });

  static const double height = 236;
  static const double _photoHeight = 120;

  final SeekItem seek;
  final VoidCallback onAction;
  final VoidCallback? onTap;
  final String actionLabel;
  final bool actionDone;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final linked = seek.matchedProductId != null;
    final title = linked && seek.matchedProductTitle?.isNotEmpty == true
        ? seek.matchedProductTitle!
        : seek.queryText;
    final titleStyle = textTheme.bodyMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: AppTheme.primaryText,
      height: 1.25,
    );
    final placeholder = Container(
      color: AppTheme.secondaryBackground,
      child: const Center(
        child: Icon(Icons.shopping_bag_outlined, color: AppTheme.tertiary, size: 32),
      ),
    );
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: _photoHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: linked
                          ? ProductPhoto(
                              url: seek.matchedProductPhoto ?? '',
                              fallback: placeholder,
                            )
                          // No product: what was asked for fills the
                          // photo's place, so it's the card's headline.
                          : Container(
                              color: AppTheme.secondaryBackground,
                              padding: const EdgeInsets.all(12),
                              alignment: Alignment.center,
                              child: Text(
                                seek.queryText,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.primaryText,
                                  height: 1.25,
                                ),
                              ),
                            ),
                    ),
                    if (onMore != null)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Material(
                          color: AppTheme.surface.withValues(alpha: 0.85),
                          shape: const CircleBorder(),
                          child: IconButton(
                            icon: const Icon(Icons.more_vert, size: 18),
                            tooltip: 'More options',
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                            color: AppTheme.secondaryText,
                            onPressed: onMore,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // The title's two-line slot is reserved either way, so the
              // buttons line up across the grid.
              SizedBox(
                height: 36,
                child: linked
                    ? Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      )
                    : null,
              ),
              const Spacer(),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: onAction,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: const BorderSide(color: AppTheme.primary, width: 1.5),
                    backgroundColor: actionDone ? AppTheme.alternate : null,
                    textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                  child: Text(actionLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Who's asking" for an ask: the named asker and how many others asked
/// for the same thing, or an anonymous line when the asker isn't named.
List<InlineSpan> _askerSpans(SeekItem seek, TextStyle? style) {
  final name = seek.attributed
      ? (seek.seekerDisplayName?.isNotEmpty == true
            ? seek.seekerDisplayName!
            : (seek.seekerUserName ?? ''))
      : null;
  if (name == null) {
    return const [TextSpan(text: 'Someone you follow is asking for a review')];
  }
  final others = seek.otherSeekersCount;
  return [
    TextSpan(text: name, style: style?.copyWith(fontWeight: FontWeight.w700)),
    TextSpan(
      text: others == 0
          ? ' is asking for a review'
          : ' and $others other${others == 1 ? '' : 's'} are asking for a review',
    ),
  ];
}

/// A full-width ask: the product's photo (or an icon for a plain text ask),
/// its name, who's asking, and a compact button — a short row rather than
/// a tall card. Also placed on its own between Home's products.
class SeekRow extends StatelessWidget {
  const SeekRow({
    super.key,
    required this.seek,
    required this.onAction,
    this.onTap,
    this.actionLabel = 'Add Review',
    this.actionDone = false,
  });

  final SeekItem seek;
  final VoidCallback onAction;
  final VoidCallback? onTap;
  final String actionLabel;
  final bool actionDone;

  static const double _photoSize = 60;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final linked = seek.matchedProductId != null;
    final title = linked && seek.matchedProductTitle?.isNotEmpty == true
        ? seek.matchedProductTitle!
        : seek.queryText;
    final askerStyle = textTheme.bodySmall?.copyWith(
      color: AppTheme.secondaryText,
      height: 1.3,
    );
    final placeholder = Container(
      width: _photoSize,
      height: _photoSize,
      color: AppTheme.secondaryBackground,
      child: Icon(
        linked ? Icons.shopping_bag_outlined : Icons.search_rounded,
        color: AppTheme.tertiary,
        size: 26,
      ),
    );
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: _photoSize,
                  height: _photoSize,
                  child: linked
                      ? ProductPhoto(
                          url: seek.matchedProductPhoto ?? '',
                          padding: const EdgeInsets.all(4),
                          fallback: placeholder,
                        )
                      : placeholder,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(style: askerStyle, children: _askerSpans(seek, askerStyle)),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  side: const BorderSide(color: AppTheme.primary, width: 1.5),
                  backgroundColor: actionDone ? AppTheme.alternate : null,
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
                child: Text(actionLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Stands in for a [SeekingReviewsCarousel] section while its asks load:
/// the title, then [count] rows ([grid] false, the [listLayout] look) or
/// cards in two columns ([grid] true, the [gridLayout] look).
class SeekingReviewsSkeleton extends StatelessWidget {
  const SeekingReviewsSkeleton({super.key, this.grid = false, this.count = 3});

  final bool grid;
  final int count;

  Widget _card({required double height, required Widget child}) => Card(
        color: AppTheme.surface,
        elevation: 1.5,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: SizedBox(
          height: height,
          child: Padding(padding: const EdgeInsets.all(12), child: child),
        ),
      );

  Widget _row() => _card(
        height: 84,
        child: const Row(
          children: [
            Bone(width: SeekRow._photoSize, height: SeekRow._photoSize, radius: 10),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Bone(width: 150, height: 11),
                  SizedBox(height: 8),
                  Bone(height: 13),
                ],
              ),
            ),
            SizedBox(width: 10),
            Bone(width: 84, height: 30, radius: 999),
          ],
        ),
      );

  Widget _gridCard() => _card(
        height: _SeekCard.height,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Bone(height: 11),
            SizedBox(height: 6),
            Bone(width: 80, height: 11),
            SizedBox(height: 14),
            Bone(height: 15),
            Spacer(),
            Bone(height: 28, radius: 999),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Skeleton(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Bone(width: 220, height: 16),
            const SizedBox(height: 14),
            if (grid)
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisExtent: _SeekCard.height,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: count,
                itemBuilder: (context, i) => _gridCard(),
              )
            else
              for (var i = 0; i < count; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _row(),
              ],
          ],
        ),
      ),
    );
  }
}
