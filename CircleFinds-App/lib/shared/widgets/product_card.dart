import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/product_item.dart';
import 'photo_hero.dart';
import 'product_photo.dart';

class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.product,
    required this.ownerName,
    this.onTap,
    this.onOwnerTap,
    this.gridMode = false,
    this.heroTag,
  });

  final ProductItem product;
  final String ownerName;
  final VoidCallback? onTap;
  final VoidCallback? onOwnerTap;
  final bool gridMode;

  /// Pass the same tag to ProductDetailPage so the photo flies into it.
  final String? heroTag;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: gridMode ? _buildGridCard(context) : _buildListCard(context),
      ),
    );
  }

  Widget _buildGridCard(BuildContext context) {
    return Padding(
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
                child: ProductPhoto(url: product.photo, fallback: _fallback()),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppTheme.alternate,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          product.isUseMark ? Icons.check_circle_rounded : Icons.star_rounded,
                          color: product.isUseMark ? AppTheme.primary : AppTheme.star,
                          size: 16,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          product.isUseMark ? 'Uses this' : product.rating.toStringAsFixed(1),
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                color: AppTheme.primaryText,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (onOwnerTap != null)
                InkWell(
                  onTap: onOwnerTap,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTheme.secondaryBackground,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Icon(Icons.person_outline, size: 16, color: AppTheme.tertiary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Title/review take whatever height is left and clip there,
                // so the owner name below always stays inside the card even
                // when a parent gives it less room than it'd like.
                Expanded(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          product.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                color: AppTheme.primaryText,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (product.review.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            product.review,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: AppTheme.secondaryText,
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    ownerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListCard(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          PhotoHero(
            tag: heroTag,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 80,
                height: 80,
                child: ProductPhoto(
                  url: product.photo,
                  fallback: _fallback(),
                  padding: const EdgeInsets.all(6),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.primaryText,
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                if (product.review.isNotEmpty)
                  Text(
                    product.review,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: AppTheme.secondaryText,
                        ),
                  ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: onOwnerTap,
                  child: Text(
                    ownerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            children: [
              Row(
                children: [
                  Icon(
                    product.isUseMark ? Icons.check_circle_rounded : Icons.star,
                    color: product.isUseMark ? AppTheme.primary : AppTheme.star,
                    size: 20,
                  ),
                  Text(product.isUseMark ? 'Uses this' : product.rating.toStringAsFixed(1)),
                ],
              ),
              const SizedBox(height: 10),
              if (onOwnerTap != null)
                IconButton(
                  onPressed: onOwnerTap,
                  icon: const Icon(Icons.person_outline, color: AppTheme.tertiary),
                ),
            ],
          )
        ],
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
