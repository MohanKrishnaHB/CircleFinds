import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/community_product_summary.dart';
import 'photo_hero.dart';
import 'product_photo.dart';

/// The product card on Home and Search, for products from the viewer's
/// circle and the wider community alike — one card per product, never per
/// review, and no review text. Shows the overall average rating, then who
/// reviewed it: "Priya and 3 others" when someone the viewer follows did
/// (or "You and 2 others"), otherwise just the review count.
class CommunityProductCard extends StatelessWidget {
  const CommunityProductCard({
    super.key,
    required this.item,
    required this.onTap,
    this.heroTag,
  });

  /// Grid cell height that fits this card's layout.
  static const gridExtent = 290.0;

  final CommunityProductSummary item;
  final VoidCallback onTap;

  /// Pass the same tag to ProductDetailPage so the photo flies into it.
  final String? heroTag;

  String get _reviewersLabel {
    final name = item.reviewerIsSelf ? 'You' : item.reviewerName;
    final count = item.reviewCount;
    if (name == null || name.isEmpty) {
      return count == 1 ? '1 review' : '$count reviews';
    }
    final others = count - 1;
    if (others <= 0) return name;
    return others == 1 ? '$name and 1 other' : '$name and $others others';
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final rating = item.averageRating;
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PhotoHero(
                tag: heroTag,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: ProductPhoto(url: item.photo, fallback: _fallback()),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (rating != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.alternate,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.star_rounded, color: AppTheme.star, size: 16),
                      const SizedBox(width: 3),
                      Text(
                        rating.toStringAsFixed(1),
                        style: textTheme.labelMedium?.copyWith(
                          color: AppTheme.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              // Takes whatever height is left and clips there, so the
              // reviewers line below always stays inside the card.
              Expanded(
                child: Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: AppTheme.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                _reviewersLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(
                  color: AppTheme.secondaryText,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallback() => Container(
        color: AppTheme.secondaryBackground,
        child: const Center(
          child: Icon(Icons.shopping_bag_outlined, color: AppTheme.tertiary, size: 28),
        ),
      );
}
