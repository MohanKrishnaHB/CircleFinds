import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/product_reviews_bundle.dart';
import '../../shared/widgets/feature_help_card.dart';
import '../../shared/widgets/photo_hero.dart';
import '../../shared/widgets/title_hero.dart';

/// What the user entered on [WriteReviewPage].
typedef ReviewDraft = ({double rating, String text, String referralInfo});

/// Its own page for adding (or, with [existing], editing) a review: the
/// product's photo and name at the top, then big stars, the review text and
/// a coupon/referral field.
///
/// [onSubmit] saves the review and says whether it worked. It may navigate
/// away itself (onboarding moves on to the next step); otherwise this page
/// closes once the save succeeds.
class WriteReviewPage extends StatefulWidget {
  const WriteReviewPage({
    super.key,
    required this.productTitle,
    required this.productPhoto,
    required this.onSubmit,
    this.existing,
    this.onEditDetails,
    this.photoHeroTag,
    this.titleHeroTag,
  });

  final String productTitle;
  final String productPhoto;
  final Future<bool> Function(ReviewDraft draft) onSubmit;
  final ReviewSummary? existing;

  /// Set when the product's details were just fetched from a pasted link:
  /// shows a note inviting the user to correct them, and opens the editor.
  /// Resolves to the corrected details, or null if nothing changed.
  final Future<({String title, String photo})?> Function()? onEditDetails;

  /// The product page's own Hero tags for its photo and title, so they
  /// fly into this page's header and back out when it closes.
  final String? photoHeroTag;
  final String? titleHeroTag;

  @override
  State<WriteReviewPage> createState() => _WriteReviewPageState();
}

class _WriteReviewPageState extends State<WriteReviewPage> {
  late double _rating = widget.existing?.rating ?? 0;
  late final _textController = TextEditingController(text: widget.existing?.reviewText ?? '');
  late final _referralController = TextEditingController(text: widget.existing?.referralInfo ?? '');
  bool _submitting = false;
  late String _title = widget.productTitle;
  late String _photo = widget.productPhoto;

  static const _ratingLabels = ['Poor', 'Fair', 'Okay', 'Good', 'Excellent'];

  @override
  void dispose() {
    _textController.dispose();
    _referralController.dispose();
    super.dispose();
  }

  /// Two rating-appropriate quick-tap suggestions, keyed off the selected
  /// star count.
  (String, String) _suggestionsForRating() {
    switch (_rating.round().clamp(1, 5)) {
      case 1:
        return ("It's not good, I don't recommend it", 'Would not buy this again');
      case 2:
        return ("It didn't meet my expectations", 'There are better alternatives');
      case 3:
        return ('You can try it once', "It's okay for the price");
      case 4:
        return ("It's good, I recommend it", 'Does what it promises');
      default:
        return ("It's really good, you should try it", 'I really recommend it');
    }
  }

  Future<void> _submit() async {
    if (_rating <= 0 || _submitting) return;
    FocusScope.of(context).unfocus();
    setState(() => _submitting = true);
    final saved = await widget.onSubmit((
      rating: _rating,
      text: _textController.text.trim(),
      referralInfo: _referralController.text.trim(),
    ));
    if (!mounted) return;
    // onSubmit may already have moved on (onboarding's next step, or back
    // to Home); only close this page if it's still the one on screen.
    if (saved && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    } else {
      setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.existing != null ? 'Edit Review' : 'How was the item?'),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            children: [
              _buildProductHeader(textTheme),
              if (widget.onEditDetails != null) _buildFetchedDetailsNote(textTheme),
              const SizedBox(height: 28),
              _buildRatingPicker(textTheme),
              _buildSuggestionChips(),
              const SizedBox(height: 20),
              TextField(
                controller: _textController,
                minLines: 4,
                maxLines: 8,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: 'Write your review (optional)',
                  filled: true,
                  fillColor: AppTheme.secondaryBackground,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Coupon code or referral link',
                    style: textTheme.bodySmall?.copyWith(
                      color: AppTheme.secondaryText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const HelpIconButton(
                    heroTag: 'referral-input-help',
                    icon: Icons.card_giftcard_rounded,
                    title: 'Have a coupon or referral link?',
                    description:
                        "If you have a referral code, referral link, or coupon code for this product or brand, "
                        "paste it below so your friends can use it. You might get a referral bonus if the brand "
                        "offers one — and your friends might get a discount too.",
                    size: 16,
                  ),
                ],
              ),
              TextField(
                controller: _referralController,
                decoration: InputDecoration(
                  hintText: 'Optional',
                  filled: true,
                  fillColor: AppTheme.secondaryBackground,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _rating > 0 && !_submitting ? _submit : null,
                child: Text(
                  _submitting
                      ? 'Saving...'
                      : widget.existing != null
                      ? 'Save'
                      : 'Submit',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // This page is only ever opened from the product's own page, so tapping
  // the product goes back there.
  Widget _buildProductHeader(TextTheme textTheme) {
    return GestureDetector(
      onTap: () => Navigator.maybePop(context),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 72,
              height: 72,
              color: AppTheme.secondaryBackground,
              child: PhotoHero(
                tag: widget.photoHeroTag,
                child: _photo.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: _photo,
                        fit: BoxFit.contain,
                        fadeInDuration: Duration.zero,
                        errorWidget: (_, _, _) =>
                            Icon(Icons.image_outlined, color: AppTheme.separator),
                      )
                    : Icon(Icons.image_outlined, color: AppTheme.separator),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(child: _buildTitle(textTheme)),
        ],
      ),
    );
  }

  Widget _buildTitle(TextTheme textTheme) {
    // Same line height as the product page's title, so the Hero flight
    // between the two blends sizes without the lines jumping.
    final style = textTheme.titleSmall?.copyWith(
      color: AppTheme.primaryText,
      fontWeight: FontWeight.w700,
      height: 1.25,
    );
    final text = Text(
      _title,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final tag = widget.titleHeroTag;
    return tag == null ? text : TitleHero(tag: tag, text: _title, style: style, child: text);
  }

  /// "We got these details from your link — fix anything that's off."
  Widget _buildFetchedDetailsNote(TextTheme textTheme) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
      decoration: BoxDecoration(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 18, color: AppTheme.secondaryText),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'We fetched these product details from your link. '
                  "If the name or photo doesn't look right, please update it for us.",
                  style: textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText, height: 1.35),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                final updated = await widget.onEditDetails!();
                if (updated == null || !mounted) return;
                setState(() {
                  _title = updated.title;
                  if (updated.photo.isNotEmpty) _photo = updated.photo;
                });
              },
              child: const Text('Edit details'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRatingPicker(TextTheme textTheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 1; i <= 5; i++)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _rating = i.toDouble()),
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                    i <= _rating ? Icons.star_rounded : Icons.star_outline_rounded,
                    color: AppTheme.star,
                    size: 48,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _rating > 0 ? _ratingLabels[_rating.round().clamp(1, 5) - 1] : 'Tap a star to rate',
          style: textTheme.bodyMedium?.copyWith(
            color: _rating > 0 ? AppTheme.primaryText : AppTheme.secondaryText,
            fontWeight: _rating > 0 ? FontWeight.w700 : null,
          ),
        ),
      ],
    );
  }

  /// A small titled row of tap-to-fill comments for the picked rating —
  /// compact pills, so they read as suggestions rather than buttons.
  Widget _buildSuggestionChips() {
    if (_rating <= 0) return const SizedBox.shrink();
    final (good, bad) = _suggestionsForRating();
    final textTheme = Theme.of(context).textTheme;
    Widget pill(String text) => Material(
      color: AppTheme.secondaryBackground,
      shape: StadiumBorder(side: BorderSide(color: AppTheme.separator)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => _textController.text = text,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            text,
            style: textTheme.bodySmall?.copyWith(color: AppTheme.primaryText),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Review comment suggestions',
            style: textTheme.bodySmall?.copyWith(
              color: AppTheme.secondaryText,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [pill(good), pill(bad)],
          ),
        ],
      ),
    );
  }
}
