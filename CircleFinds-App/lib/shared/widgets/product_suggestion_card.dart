import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import 'photo_hero.dart';
import 'state_swap.dart';
import 'product_photo.dart';

/// A product card for a suggestion grid — image, title, and an action
/// button (label configurable via [buttonLabel] — "Add Review" on the
/// Add-Review page, "Ask"/"Asked ✓" on the Seek Review page). Same shell as
/// search_page.dart's Amazon fallback card, with the button appended.
/// Tapping the card body (image or title) does whatever [onTap] says — null
/// when there's nothing sensible to navigate to yet (e.g. an unresolved
/// Amazon result); tapping the button always fires [onAddReview].
class ProductSuggestionCard extends StatelessWidget {
  const ProductSuggestionCard({
    super.key,
    required this.photo,
    required this.title,
    this.onTap,
    required this.onAddReview,
    this.busy = false,
    this.seekingName,
    this.seekingCount = 0,
    this.buttonLabel = 'Add Review',
    this.actionCompleted = false,
    this.heroTag,
  });

  final String photo;
  final String title;
  final VoidCallback? onTap;
  final VoidCallback onAddReview;
  final bool busy;

  /// When set, a small line above the button — "X is asking for a review"
  /// or "X and N others are asking for a review" — from people in the
  /// viewer's own circle.
  final String? seekingName;
  final int seekingCount;

  final String buttonLabel;

  /// When true, renders the button as an OutlinedButton (a lighter "done"
  /// look) instead of the default FilledButton — used for an already-asked
  /// state on the Seek Review page.
  final bool actionCompleted;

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
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: PhotoHero(
                  tag: heroTag,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: double.infinity,
                      child: ProductPhoto(url: photo, fallback: _fallback()),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText,
                    ),
              ),
              if (seekingCount > 0) ...[
                const SizedBox(height: 4),
                Text(
                  seekingCount == 1
                      ? '$seekingName is asking for a review'
                      : '$seekingName and ${seekingCount - 1} other${seekingCount - 1 > 1 ? 's' : ''} '
                          'are asking for a review',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.secondaryText,
                      ),
                ),
              ],
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: StateSwap(
                  stateKey: (actionCompleted, busy, buttonLabel),
                  child: actionCompleted
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onPressed: busy ? null : onAddReview,
                          child: busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(buttonLabel),
                        )
                      : FilledButton(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onPressed: busy ? null : onAddReview,
                          child: busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Text(buttonLabel),
                        ),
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
