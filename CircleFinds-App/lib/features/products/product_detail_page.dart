import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/models/product_ai_summary.dart';
import '../../core/models/product_item.dart';
import '../../core/models/product_reviews_bundle.dart';
import '../../core/models/public_user.dart';
import '../../core/services/guest_quota.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/block_dialog.dart';
import '../../shared/utils/report_dialog.dart';
import '../../shared/widgets/action_sheet.dart';
import '../../shared/widgets/ai_summary_card.dart';
import '../../shared/utils/require_login.dart';
import '../../shared/widgets/locked_preview.dart';
import '../../shared/utils/share_utils.dart';
import '../../shared/widgets/spotlight_tip.dart';
import '../../shared/widgets/feature_help_card.dart';
import '../../shared/widgets/helped_friends_dialog.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/utils/open_link.dart';
import '../../shared/widgets/photo_hero.dart';
import '../../shared/widgets/title_hero.dart';
import '../home/app_shell.dart';
import '../profile/review_likes_page.dart';
import '../profile/user_profile_page.dart';
import 'add_review/seek_review_page.dart';
import 'edit_product_details_sheet.dart';
import 'write_review_page.dart';
import '../../shared/widgets/state_swap.dart';
import '../../shared/widgets/sync_contacts_card.dart';
import '../../shared/utils/onboarding_step_route.dart';
import '../../shared/utils/image_background_color.dart';
import '../../shared/utils/toast.dart';
import '../../shared/widgets/ask_for_reviews_sheet.dart';
import '../../shared/widgets/skeleton.dart';

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({
    super.key,
    required this.product,
    this.openAddReviewForm = false,
    this.onboarding = false,
    this.finishToHomeOnSubmit = false,
    this.fromPastedLink = false,
    this.heroTag,
    this.onAskedChanged,
    this.resolveProduct,
    this.promptAskIfNoReviews = false,
  });

  final ProductItem product;

  /// Opens the Add Review page on first load — used when arriving here
  /// straight from the Add-Review page's "Add Review" tap on a product
  /// suggestion, so there's no extra tap once the product exists.
  final bool openAddReviewForm;

  /// When true, a successful review submission advances onboarding to the
  /// Seek Review step (the final one) instead of just reloading this page
  /// in place — threaded through from AddReviewEntryPage's own onboarding
  /// flag.
  final bool onboarding;

  /// When true, a successful review submission navigates to a fresh,
  /// refreshed Home instead of reloading this page in place — used for the
  /// manual "add your own product" flow, where the whole search/manual-entry
  /// stack behind this page is no longer useful to go back into.
  final bool finishToHomeOnSubmit;

  /// The product was just created from a link the user pasted, so its
  /// fetched name/photo may be off — this page (and Add Review) offers to
  /// correct them while nobody else has reviewed it.
  final bool fromPastedLink;

  /// Tag of the card photo this page was opened from, so that photo flies
  /// into the header image. Null when opened from anywhere without one.
  final String? heroTag;

  /// Called with the new state whenever the Ask Review button is toggled,
  /// so whoever opened this page (the Seek Review grid) can update its own
  /// card right away. A callback rather than a pop result: intercepting the
  /// pop to attach a result would disable iOS's edge-swipe back.
  final ValueChanged<bool>? onAskedChanged;

  /// For a store search result not in the catalog yet: saves it there and
  /// gives back its id. The page opens
  /// straight away on [product]'s title and photo, showing its skeleton
  /// until this and the reviews have loaded — instead of the card that
  /// opened it waiting on a spinner first. [product]'s id is ignored then.
  final Future<int?> Function()? resolveProduct;

  /// Opened from Search: if nobody has reviewed the product yet, a sheet
  /// floats up once offering to ask the user's friends about it.
  final bool promptAskIfNoReviews;

  @override
  State<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends State<ProductDetailPage> {
  late ProductItem _product;
  // The header keeps the photo the tapped card already showed (and flew in
  // as the Hero) rather than swapping to the catalog's copy once loaded —
  // often a different URL for the same picture, which would reload it with
  // a flash. Only an edit of the product's details replaces it.
  late String _headerPhoto = widget.product.photo;
  ProductReviewsBundle? _bundle;
  bool _loading = true;
  bool _titleExpanded = false;
  bool _seekersExpanded = false;

  // Gates the Friend Reviews / AI Summary tab selector above the reviews
  // list — flip off to pull AI Summary again.
  static const _aiSummaryEnabled = true;
  ProductAiSummary? _aiSummary;
  bool _aiSummaryLoading = false;
  bool _aiSummaryLoadAttempted = false;
  bool _communityRefreshing = false;
  bool _internetRefreshing = false;
  // Tap the "Updated ..." text on either card to toggle between a relative
  // ("2 weeks ago") and absolute ("Oct 2, 2026") reading — independently
  // per card.
  bool _communityDateAbsolute = false;
  bool _internetDateAbsolute = false;

  // Guests: whether this product would go past their free AI summaries,
  // and how many of those they've used (see GuestQuota).
  bool _aiQuotaReached = false;
  int _aiQuotaUsed = 0;
  // Guests: whether this product's reviews are past their limit.
  bool _reviewQuotaReached = false;
  bool? _wasGuest;

  bool _askingReview = false;
  bool _markingUse = false;
  // Targets for the first-visit tour of this page's actions.
  final _useButtonKey = GlobalKey();
  final _addButtonKey = GlobalKey();
  final _askButtonKey = GlobalKey();
  final _linkKey = GlobalKey();
  final _aiTabKey = GlobalKey();
  final _menuKey = GlobalKey();
  final Set<String> _likeBusyIds = {};
  bool _autoOpenedAddReviewForm = false;
  final Set<int> _followBusyIds = {};
  final Map<int, String?> _followStatusOverrides = {};
  // The route's primary controller (not a private one) so iOS's
  // tap-the-status-bar-to-scroll-to-top still reaches this page.
  ScrollController get _scrollController => PrimaryScrollController.of(context);

  String get _productId =>
      _product.productId.isNotEmpty ? _product.productId : _product.id;

  // The header photo and title fly into the Add Review page and back, so
  // they always carry a tag — the photo keeps the card's when it came from
  // one, so the flight back to that card still works.
  String get _photoHeroTag => widget.heroTag ?? 'product-detail/photo-$_productId';
  String get _titleHeroTag => 'product-detail/title-$_productId';

  @override
  void initState() {
    super.initState();
    _product = widget.product;
    widget.resolveProduct == null ? _loadReviews() : _resolveThenLoad();
  }

  Future<void> _resolveThenLoad() async {
    final messenger = ScaffoldMessenger.of(context);
    final productId = await widget.resolveProduct!();
    if (!mounted) return;
    if (productId == null) {
      messenger.showErrorToast('Could not open this product. Try again.');
      Navigator.of(context).maybePop();
      return;
    }
    final p = _product;
    _product = ProductItem(
      id: '$productId',
      productId: '$productId',
      title: p.title,
      link: p.link,
      photo: p.photo,
      rating: p.rating,
      review: p.review,
      description: p.description,
      ownerId: p.ownerId,
      ownerUserName: p.ownerUserName,
      profileLink: p.profileLink,
    );
    await _loadReviews();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Logging in from the sheet while on this page swaps the guest preview
    // for the full page in place.
    final isGuest = Provider.of<SessionController>(context).isGuest;
    final wasGuest = _wasGuest;
    _wasGuest = isGuest;
    if (wasGuest == true && !isGuest) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _aiSummary = null;
        _aiQuotaReached = false;
        _reviewQuotaReached = false;
        _aiSummaryLoadAttempted = false;
        _loadReviews();
      });
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadReviews() async {
    final session = context.read<SessionController>();
    final bundle = session.isGuest
        ? await session.apiService.getPublicProduct(_productId)
        : await session.apiService.getProductReviews(session.token, _productId);
    // Guests read reviews on a limited number of products; past that the
    // product still shows, with its reviews behind a login prompt. Only a
    // product that actually has a review to show counts.
    var reviewQuotaReached = false;
    if (session.isGuest && bundle != null && bundle.public.isNotEmpty) {
      final quota = await GuestQuota.reviews.check(_productId);
      reviewQuotaReached = !quota.allowed;
      if (quota.allowed) await GuestQuota.reviews.record(_productId);
    }
    if (!mounted) return;
    setState(() {
      _bundle = bundle;
      _reviewQuotaReached = reviewQuotaReached;
      _loading = false;
    });
    // The AI summary sits in the page itself (after friends' reviews), so
    // it loads along with it — once, when the product has a real id.
    if (_aiSummaryEnabled && !_aiSummaryLoadAttempted && int.tryParse(_productId) != null) {
      _aiSummaryLoadAttempted = true;
      _loadAiSummary();
    }
    if (widget.openAddReviewForm &&
        !_autoOpenedAddReviewForm &&
        bundle != null &&
        bundle.yourReview == null) {
      _autoOpenedAddReviewForm = true;
      _openWriteReview();
    } else if (!widget.onboarding && bundle != null) {
      _shouldPromptAsk(bundle) ? _promptAsk() : _showTour();
    }
  }

  bool _askPrompted = false;

  /// Only once per visit, for a signed-in user who hasn't already asked,
  /// on a product with no real review from anyone — friends' bare "I use
  /// this" marks don't count.
  bool _shouldPromptAsk(ProductReviewsBundle bundle) =>
      widget.promptAskIfNoReviews &&
      !_askPrompted &&
      !context.read<SessionController>().isGuest &&
      !bundle.alreadyAskedForReview &&
      bundle.yourReview == null &&
      bundle.following.every((review) => review.isUseMark) &&
      bundle.secondDegree.isEmpty &&
      bundle.public.isEmpty &&
      bundle.privateReviewers.isEmpty &&
      bundle.lockedCount == 0;

  /// Waits for the photo's Hero flight to land, like the tour.
  Future<void> _promptAsk() async {
    _askPrompted = true;
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (await showAskForReviewsSheet(context) && mounted) _onAskReviewPressed();
  }

  /// A short spotlight tour of the page's actions — whichever of them are
  /// on screen. On its own only on the first visit; [replay] (the ⋮ menu's
  /// "Take a Tour") runs it again, back at the top so every step is in
  /// view. Waits a beat so the page (and its photo's Hero flight, or the
  /// closing menu) has settled.
  Future<void> _showTour({bool replay = false}) async {
    if (replay && _scrollController.hasClients && _scrollController.offset > 0) {
      await _scrollController.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    }
    final store = _storeName(_bundle?.productLink ?? _product.link);
    Future.delayed(Duration(milliseconds: replay ? 250 : 600), () {
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final steps = [
          SpotlightStep(
            targetKey: _useButtonKey,
            icon: Icons.check_circle_rounded,
            title: 'Use this product?',
            description:
                "Mark \"I use this\" with one tap, no detailed review needed. "
                "Your friends will know you use it and can reach out to you if they have questions.",
          ),
          SpotlightStep(
            targetKey: _addButtonKey,
            icon: Icons.rate_review_rounded,
            title: 'Add a review',
            description:
                'Rate it and say what you think, so friends looking at it know what to expect.',
          ),
          SpotlightStep(
            targetKey: _askButtonKey,
            icon: Icons.forum_rounded,
            title: 'Ask your friends',
            description:
                'Not sure about it yet? Ask your friend circle to review it.',
          ),
          if (store != null)
            SpotlightStep(
              targetKey: _linkKey,
              icon: Icons.open_in_new_rounded,
              title: 'View on $store',
              description:
                  'Open the product on $store to check the price or buy it.',
            ),
          if (_aiSummaryEnabled)
            SpotlightStep(
              targetKey: _aiTabKey,
              icon: Icons.auto_awesome_rounded,
              title: 'AI Summary',
              description:
                  'A quick read of what reviewers and the internet say about it.',
            ),
          SpotlightStep(
            targetKey: _menuKey,
            icon: Icons.more_vert_rounded,
            title: 'More options',
            description:
                'Share this product, or change your review, ask or list, from here.',
          ),
      ];
      replay
          ? showSpotlightTour(context, steps: steps)
          : showSpotlightTourOnce(context, seenKey: AppConfig.productTourSeenKey, steps: steps);
    });
  }

  /// "Amazon" / "Flipkart" for those stores' links, else the link's site;
  /// null without a usable link.
  String? _storeName(String link) {
    final host = (Uri.tryParse(link)?.host ?? '').toLowerCase().replaceFirst(
      RegExp(r'^www\.'),
      '',
    );
    if (host.isEmpty) return null;
    if (host.contains('amazon') || host.contains('amzn')) return 'Amazon';
    if (host.contains('flipkart') || host == 'fkrt.it') return 'Flipkart';
    return host;
  }

  /// The ⋮ menu in the app bar: share first, then every action on this
  /// product, worded for what the user has already done (reviewed, marked
  /// "I use this", asked).
  Future<void> _showProductMenu() async {
    final bundle = _bundle;
    final link = bundle?.productLink ?? _product.link;
    final store = _storeName(link);
    final yourReview = bundle?.yourReview;
    final asked = bundle?.alreadyAskedForReview == true;
    final action = await showActionSheet<String>(
      context,
      title: bundle?.productTitle ?? _product.title,
      items: [
        const ActionSheetItem(
          value: 'share',
          icon: Icons.ios_share,
          label: 'Share This Product',
        ),
        if (store != null)
          ActionSheetItem(
            value: 'link',
            icon: Icons.open_in_new,
            label: 'View on $store',
          ),
        if (bundle != null) ...[
          if (yourReview == null) ...[
            const ActionSheetItem(
              value: 'use',
              icon: Icons.check_circle_outline,
              label: 'Mark as "I use this"',
            ),
            const ActionSheetItem(
              value: 'review',
              icon: Icons.rate_review_outlined,
              label: 'Add Review',
            ),
          ] else if (yourReview.isUseMark) ...[
            const ActionSheetItem(
              value: 'review',
              icon: Icons.rate_review_outlined,
              label: 'Write a Review',
            ),
            const ActionSheetItem(
              value: 'use',
              icon: Icons.remove_circle_outline,
              label: 'Remove "I use this"',
              destructive: true,
            ),
          ] else ...[
            const ActionSheetItem(
              value: 'edit',
              icon: Icons.edit_outlined,
              label: 'Edit Your Review',
            ),
            const ActionSheetItem(
              value: 'delete',
              icon: Icons.delete_outline,
              label: 'Delete Your Review',
              destructive: true,
            ),
          ],
          asked
              ? const ActionSheetItem(
                  value: 'ask',
                  icon: Icons.cancel_outlined,
                  label: 'Cancel Your Review Request',
                  destructive: true,
                )
              : const ActionSheetItem(
                  value: 'ask',
                  icon: Icons.forum_outlined,
                  label: 'Ask Friends for Reviews',
                ),
          if (_canEditDetails)
            const ActionSheetItem(
              value: 'details',
              icon: Icons.edit_note,
              label: 'Edit Product Details',
            ),
        ],
        const ActionSheetItem(
          value: 'tour',
          icon: Icons.tour_outlined,
          label: 'Take a Tour',
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'share':
        _shareProduct();
      case 'link':
        openExternalLink(link);
      case 'use':
        _onUsePressed();
      case 'review':
        _onAddReviewPressed();
      case 'edit':
        _openWriteReview(existing: yourReview);
      case 'delete':
        _deleteYourReview(yourReview!);
      case 'ask':
        _onAskReviewPressed();
      case 'details':
        _editProductDetails();
      case 'tour':
        _showTour(replay: true);
    }
  }

  void _openProfile(int userId) {
    if (context.read<SessionController>().isGuest) {
      requireLogin(context, title: 'Log in to see their profile');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserProfilePage(userId: userId)),
    );
  }

  void _openLikes(ReviewSummary review) {
    if (context.read<SessionController>().isGuest) {
      requireLogin(context, title: 'Log in to see who liked this');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ReviewLikesPage(reviewId: review.id)),
    );
  }

  String _starsText(double rating) {
    final filled = rating.round().clamp(0, 5);
    return '★' * filled + '☆' * (5 - filled);
  }

  void _shareReview(ReviewSummary review, {required bool isOwnReview}) {
    final link = _bundle?.productLink ?? _product.link;
    final reviewerName = review.ownerName.isNotEmpty
        ? review.ownerName
        : review.ownerUserName;
    final stars = _starsText(review.rating);
    final appLink = '${AppConfig.websiteUrl}/app';

    final buffer = StringBuffer()
      ..writeln(
        review.isUseMark
            ? (isOwnReview ? 'Hey, I use this product' : 'Hey, my friend $reviewerName uses this product')
            : isOwnReview
            ? 'Hey, here is my review on this product $stars'
            : 'Hey, here is what my friend $reviewerName has to say about this product $stars',
      );
    if (review.reviewText.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('"${review.reviewText}"');
    }
    if (link.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(link);
    }
    buffer
      ..writeln()
      ..writeln(
        isOwnReview
            ? 'For more reviews from me, sign up for CircleFinds: $appLink'
            : 'For more reviews from my friends, sign up for CircleFinds: $appLink',
      );

    shareText(context, buffer.toString().trim());
  }

  void _shareProduct() {
    final bundle = _bundle;
    final link = bundle?.productLink ?? _product.link;
    final count =
        (bundle?.following.length ?? 0) +
        (bundle?.secondDegree.length ?? 0) +
        (bundle?.public.length ?? 0) +
        (bundle?.privateReviewers.length ?? 0) +
        (bundle?.yourReview != null ? 1 : 0);
    final appLink = '${AppConfig.websiteUrl}/app';

    final buffer = StringBuffer()
      ..writeln(
        count > 0
            ? 'Hey, Here are the reviews from my friends on CircleFinds for this product — $count review${count == 1 ? '' : 's'} so far.'
            : 'Hey, Check out this product on CircleFinds.',
      );
    if (link.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(link);
    }
    buffer
      ..writeln()
      ..writeln('Sign up to see them: $appLink');

    shareText(context, buffer.toString().trim());
  }

  /// Footer "Add Review" — for a guest, log in first, then open the form
  /// once the full page has loaded (unless they'd already reviewed it).
  void _onAddReviewPressed() {
    if (!context.read<SessionController>().isGuest) {
      _openWriteReview();
      return;
    }
    requireLogin(
      context,
      title: 'Log in to add your review',
      then: () async {
        await _loadReviews();
        if (mounted && _bundle != null && _bundle!.yourReview == null) _openWriteReview();
      },
    );
  }

  void _onUsePressed() {
    if (!context.read<SessionController>().isGuest) {
      _toggleUse();
      return;
    }
    requireLogin(
      context,
      title: 'Log in to add this to your list',
      then: () async {
        await _loadReviews();
        if (mounted && _bundle != null && _bundle!.yourReview == null) _toggleUse();
      },
    );
  }

  /// One tap puts the product on the user's list ("I use this") so friends
  /// see it on their profile and in search; tapping again takes it off.
  Future<void> _toggleUse() async {
    final productId = int.tryParse(_productId);
    if (productId == null || _markingUse) return;

    setState(() => _markingUse = true);
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final uses = await session.apiService.toggleProductUse(session.token, productId);
    if (!mounted) return;
    if (uses == null) {
      setState(() => _markingUse = false);
      messenger.showErrorToast('Could not update your list');
      return;
    }
    await _loadReviews();
    if (!mounted) return;
    setState(() => _markingUse = false);
    messenger.showToast(
      uses ? 'Added to your list. Your friends can see you use this.' : 'Removed from your list',
    );
  }

  void _onAskReviewPressed() {
    if (!context.read<SessionController>().isGuest) {
      _toggleAskReview();
      return;
    }
    requireLogin(
      context,
      title: 'Log in to ask your friend circle about this',
      then: () async {
        await _loadReviews();
        if (mounted && _bundle?.alreadyAskedForReview == false) await _toggleAskReview();
      },
    );
  }

  /// Opens the Add Review page, or with [existing] the same page to edit
  /// the user's own review.
  void _openWriteReview({ReviewSummary? existing}) {
    final bundle = _bundle;
    Navigator.push(
      context,
      // Fades (rather than slides) so the photo and title Hero flights,
      // into the page and back out to this one, are what the eye follows.
      FadeThroughRoute(
        builder: (_) => WriteReviewPage(
          productTitle: bundle?.productTitle ?? _product.title,
          // The header's photo, so the flight starts from the same image.
          productPhoto: _headerPhoto.isNotEmpty ? _headerPhoto : (bundle?.productPhoto ?? _product.photo),
          photoHeroTag: _photoHeroTag,
          titleHeroTag: _titleHeroTag,
          existing: existing,
          onSubmit: (draft) => _submitReview(draft, editing: existing != null),
          // Only while nobody else has reviewed it — products are shared.
          onEditDetails: existing == null && _canEditDetails ? _editProductDetails : null,
        ),
      ),
    );
  }

  /// Products are shared, so fetched details can only be corrected on a
  /// product just created from the user's own pasted link, and only while
  /// nobody else has reviewed it.
  bool get _canEditDetails {
    final bundle = _bundle;
    return widget.fromPastedLink &&
        bundle != null &&
        bundle.following.isEmpty &&
        bundle.secondDegree.isEmpty &&
        bundle.public.isEmpty &&
        bundle.privateReviewers.isEmpty &&
        bundle.lockedCount == 0;
  }

  Future<({String title, String photo})?> _editProductDetails() async {
    final productId = int.tryParse(_productId);
    if (productId == null) return null;
    final updated = await showEditProductDetailsSheet(
      context,
      productId: productId,
      title: _bundle?.productTitle ?? _product.title,
      photo: _bundle?.productPhoto ?? _product.photo,
    );
    if (updated != null && mounted) {
      // Only a new photo replaces the header's — not a title-only edit.
      if (updated.photo != _bundle?.productPhoto) {
        setState(() => _headerPhoto = updated.photo);
      }
      _loadReviews();
    }
    return updated;
  }

  Future<void> _deleteYourReview(ReviewSummary yourReview) async {
    final session = context.read<SessionController>();
    final confirm =
        await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              'Delete review',
              style: TextStyle(
                color: Theme.of(dialogContext).colorScheme.onSurface,
              ),
            ),
            content: const Text('Are you sure you want to delete your review?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirm) return;

    final success = await session.apiService.deleteProduct(
      session.token,
      yourReview.id,
    );
    if (!mounted) return;
    if (success) {
      ScaffoldMessenger.of(context).showToast('Review deleted');
      setState(() => _loading = true);
      await _loadReviews();
    } else {
      ScaffoldMessenger.of(
        context,
      ).showErrorToast('Delete failed');
    }
  }

  /// Saves a review from [WriteReviewPage]; true when it worked.
  Future<bool> _submitReview(ReviewDraft draft, {required bool editing}) async {
    final productId = int.tryParse(_productId);
    if (productId == null || draft.rating <= 0) return false;

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    // Read before submitting: a review answers these asks, so they may be
    // gone from the reloaded bundle.
    final askedBy = (_bundle?.seekingReviewers ?? const <PublicUser>[])
        .where((u) => u.id != session.user?.id)
        .toList();

    final result = await session.apiService.submitReview(
      token: session.token,
      rating: draft.rating,
      reviewText: draft.text,
      referralInfo: draft.referralInfo,
      productId: productId,
    );

    if (!mounted) return false;
    if (result != null) {
      if (!editing && askedBy.isNotEmpty) {
        // Friends asked for this one: a proper thank-you instead of the
        // toast, once the review page has closed and any navigation below
        // has settled (this page may be gone by then, so the root
        // navigator shows it).
        Future.delayed(const Duration(milliseconds: 350), () {
          if (rootNavigator.mounted) {
            showHelpedFriendsDialog(rootNavigator.context, askedBy);
          }
        });
      } else {
        messenger.showToast(editing ? 'Review updated' : 'Review added');
      }
      if (widget.onboarding) {
        // Add Review is no longer the last onboarding step — advance to
        // Seek Review instead of finishing straight to AppShell.
        Navigator.of(context).pushAndRemoveUntil(
          OnboardingStepRoute(
            builder: (context) => const SeekReviewPage(onboarding: true),
          ),
          (route) => false,
        );
        return true;
      }
      if (widget.finishToHomeOnSubmit) {
        // The shell already exists in the tree here (reached via its Add
        // Review tab), so rebuilding an AppShell with the same GlobalKey
        // would just reattach that existing state — still parked on the Add
        // Review tab — instead of starting fresh. Pop back to it and switch
        // tabs explicitly instead.
        Navigator.of(context).popUntil((route) => route.isFirst);
        AppShell.shellKey.currentState?.goToHomeRefreshed();
        return true;
      }
      setState(() => _loading = true);
      _loadReviews();
      return true;
    }
    messenger.showErrorToast('Could not save review');
    return false;
  }

  Future<void> _toggleAskReview() async {
    final productId = int.tryParse(_productId);
    if (productId == null || _askingReview) return;

    setState(() => _askingReview = true);
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);

    await session.apiService.toggleProductAsk(session.token, productId);

    if (!mounted) return;
    setState(() => _loading = true);
    await _loadReviews();
    if (!mounted) return;
    setState(() => _askingReview = false);
    final asked = _bundle?.alreadyAskedForReview;
    if (asked != null) {
      messenger.showToast(asked ? 'Asked your friend circle for reviews' : 'Removed your ask');
      widget.onAskedChanged?.call(asked);
      if (asked) await PushService.instance.offerAfterAsk(context);
    }
  }

  Future<void> _toggleLike(ReviewSummary review) async {
    if (context.read<SessionController>().isGuest) {
      await requireLogin(
        context,
        title: 'Log in to like this review',
        then: () async {
          await _loadReviews();
          final bundle = _bundle;
          if (!mounted || bundle == null) return;
          final fresh = [...bundle.following, ...bundle.secondDegree, ...bundle.public]
              .where((r) => r.id == review.id)
              .firstOrNull;
          if (fresh != null && !fresh.likedByViewer) await _toggleLike(fresh);
        },
      );
      return;
    }
    if (_likeBusyIds.contains(review.id)) return;
    setState(() => _likeBusyIds.add(review.id));

    final session = context.read<SessionController>();
    await session.apiService.toggleReviewLike(session.token, review.id);

    if (!mounted) return;
    setState(() => _likeBusyIds.remove(review.id));
    await _loadReviews();
  }

  Widget _photoHeader(String photo) => _PhotoTile(photo: photo, heroTag: _photoHeroTag);

  TextStyle? _titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(
            color: AppTheme.primaryText,
            fontWeight: FontWeight.w700,
            height: 1.25,
          );

  void _onContactsSynced(List<PublicUser> matches) {
    ScaffoldMessenger.of(context).showToast(
      matches.isEmpty
          ? 'None of your contacts are on CircleFinds yet'
          : '${matches.length == 1 ? '1 contact is' : '${matches.length} contacts are'} on CircleFinds. Follow them to see their reviews.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final bundle = _bundle;
    final photo = _headerPhoto.isNotEmpty ? _headerPhoto : (bundle?.productPhoto ?? '');
    final title = bundle?.productTitle ?? _product.title;
    final link = bundle?.productLink ?? _product.link;

    final isGuest = context.watch<SessionController>().isGuest;
    final hasAnyReviews =
        bundle != null &&
        (bundle.lockedCount > 0 ||
            bundle.yourReview != null ||
            bundle.following.isNotEmpty ||
            bundle.secondDegree.isNotEmpty ||
            bundle.public.isNotEmpty);
    // Others have reviewed it but no one the viewer follows: friends from
    // their contacts may be among those reviewers.
    final onlyOthersReviewed =
        !isGuest &&
        bundle != null &&
        bundle.following.isEmpty &&
        (bundle.secondDegree.isNotEmpty ||
            bundle.public.isNotEmpty ||
            bundle.privateReviewers.isNotEmpty ||
            bundle.lockedCount > 0);

    final store = _storeName(link);
    final scaffold = Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            icon: Icon(Icons.adaptive.share),
            tooltip: 'Share This Product',
            onPressed: _shareProduct,
          ),
          if (store != null)
            IconButton(
              icon: const Icon(Icons.shopping_bag_outlined),
              tooltip: 'View on $store',
              onPressed: () => openExternalLink(link),
            ),
          IconButton(
            key: _menuKey,
            icon: const Icon(Icons.more_vert),
            tooltip: 'More',
            onPressed: _showProductMenu,
          ),
        ],
      ),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: _loading && bundle == null
            // Same RefreshIndicator > ListView > header shape as the loaded
            // view below, so the header (and its Hero, mid-flight from the
            // tapped card) is kept rather than rebuilt when data arrives.
            ? RefreshIndicator(
                onRefresh: _loadReviews,
                child: ListView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  children: [
                    // Everything above the photo matches the loaded view
                    // exactly, so the photo lands where it'll stay instead
                    // of jumping once the page loads.
                    _buildTitle(title),
                    const SizedBox(height: 10),
                    _photoHeader(photo),
                    if (link.isNotEmpty) _buildProductLink(link),
                    const SizedBox(height: 16),
                    const ProductDetailSkeleton(),
                  ],
                ),
              )
            : RefreshIndicator(
                onRefresh: _loadReviews,
                child: ListView(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  children: [
                    _buildTitle(title),
                    const SizedBox(height: 10),
                    _photoHeader(photo),
                    if (link.isNotEmpty) _buildProductLink(link),
                    const SizedBox(height: 16),
                    if (_canEditDetails) _buildEditDetailsPrompt(),
                    if (bundle != null) ..._buildInlineActions(bundle),
                    const SizedBox(height: 14),
                    if (bundle != null &&
                        (bundle.seekingReviewers.isNotEmpty || bundle.communitySeekersCount > 0))
                      _buildSeekingReviewersDropdown(bundle.seekingReviewers, bundle.communitySeekersCount),
                    // Friends first — the reviews that matter most — then
                    // the AI summary and the internet's take, and only then
                    // public accounts the viewer doesn't follow. Private
                    // accounts the viewer doesn't follow never show at all.
                    if (bundle?.yourReview != null)
                      _buildYourReviewSection(bundle!.yourReview!),
                    if (bundle != null && bundle.following.isNotEmpty)
                      _buildSection(
                        title: 'Reviews from your friend circle',
                        reviews: bundle.following,
                      ),
                    // Guests have no friends here, so for them only an
                    // entirely unreviewed product gets a note.
                    if (bundle != null &&
                        (isGuest ? !hasAnyReviews : bundle.following.isEmpty))
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 24),
                        child: Text(
                          isGuest
                              ? 'No reviews yet. Be the first to review this product!'
                              : 'None of your friends have reviewed this yet.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: AppTheme.secondaryText),
                        ),
                      ),
                    if (onlyOthersReviewed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 24),
                        child: SyncContactsCard(
                          message:
                              'Your friends may have reviewed this. Find which of your friends use this app.',
                          buttonLabel: 'Find',
                          onSynced: _onContactsSynced,
                        ),
                      ),
                    if (_aiSummaryEnabled)
                      KeyedSubtree(key: _aiTabKey, child: _buildAiSummaryTab()),
                    if (bundle != null && bundle.secondDegree.isNotEmpty)
                      _buildSection(
                        title: 'From friends of friends',
                        reviews: bundle.secondDegree,
                        showFollow: true,
                      ),
                    if (bundle != null && _reviewQuotaReached)
                      _buildReviewLimitReached(bundle)
                    else if (bundle != null && bundle.public.isNotEmpty)
                      _buildSection(
                        title: isGuest ? 'From the community' : 'More reviews from community',
                        reviews: bundle.public,
                        showFollow: !isGuest,
                      ),
                    if (bundle != null && bundle.lockedCount > 0 && !_reviewQuotaReached)
                      _buildLockedReviews(bundle),
                  ],
                ),
              ),
      ),
      bottomNavigationBar: _buildFooter(bundle),
    );

    return scaffold;
  }

  Widget _buildTitle(String title) {
    return TitleHero(
      tag: _titleHeroTag,
      text: title,
      style: _titleStyle(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final titleStyle = _titleStyle(context);
          // Unlike Text, SelectableText reserves height for the
          // full `maxLines` budget regardless of actual content
          // length — a short title inside `maxLines: 3` leaves
          // a big blank gap below it. Only cap at 3 lines (with
          // a tap-to-expand affordance) when the title would
          // actually overflow; otherwise let it size to its
          // real content with no reserved empty space.
          final needsTruncation =
              (TextPainter(
                    text: TextSpan(
                      text: title,
                      style: titleStyle,
                    ),
                    maxLines: 3,
                    textDirection: TextDirection.ltr,
                  )..layout(maxWidth: constraints.maxWidth))
                  .didExceedMaxLines;
          // SelectableText has no `overflow` param — it can't
          // show an ellipsis on its own, so the collapsed,
          // truncated state uses a plain (non-selectable) Text
          // instead; tapping it expands to the full,
          // selectable/copyable text.
          if (needsTruncation && !_titleExpanded) {
            return GestureDetector(
              onTap: () => setState(() => _titleExpanded = true),
              child: Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: titleStyle,
              ),
            );
          }
          return SelectableText(
            title,
            onTap: needsTruncation
                ? () => setState(() => _titleExpanded = false)
                : null,
            style: titleStyle,
          );
        },
      ),
    );
  }

  /// The product's link, centered under the photo: a plain text link in the
  /// theme color naming the site it opens, not a button.
  Widget _buildProductLink(String link) {
    final store = _storeName(link);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Center(
        child: InkWell(
          key: _linkKey,
          borderRadius: BorderRadius.circular(4),
          onTap: () => openExternalLink(link),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    store != null ? 'View on $store' : 'Open product link',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.open_in_new, size: 15, color: AppTheme.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Fixed footer, the same however the page was reached: "I use this"
  /// (secondary) beside Add Review (primary). Ask Review sits by the rating.
  Widget _buildFooter(ProductReviewsBundle? bundle) {
    final secondaries = [
      _useFooterButton(bundle, primary: false, key: _useButtonKey),
    ];
    final primary = _addFooterButton(bundle, primary: true, key: _addButtonKey);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: AppTheme.separator.withValues(alpha: 0.6)),
        ),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, AppTheme.bottomActionsInset),
          child: Row(
            children: [
              for (final button in secondaries) ...[
                button,
                const SizedBox(width: 8),
              ],
              Expanded(child: primary),
            ],
          ),
        ),
      ),
    );
  }

  Widget _useFooterButton(
    ProductReviewsBundle? bundle, {
    required bool primary,
    Key? key,
  }) {
    final mark = bundle?.yourReview;
    return _footerButton(
      key: key,
      primary: primary,
      // Marked: the sheet to write a review or take it off the list, so one
      // stray tap doesn't silently remove it.
      onPressed: bundle == null || _markingUse
          ? null
          : mark != null
          ? () => _showYourReviewActions(mark)
          : _onUsePressed,
      icon: mark != null ? Icons.check_rounded : Icons.add_rounded,
      label: mark != null ? 'You use this' : 'I use this',
      stateKey: (_markingUse, mark != null),
      busy: _markingUse,
    );
  }

  Widget _addFooterButton(
    ProductReviewsBundle? bundle, {
    required bool primary,
    Key? key,
  }) {
    // Once they've written a review, the same button edits it.
    final yourReview = bundle?.yourReview;
    final reviewed = yourReview != null && !yourReview.isUseMark;
    return _footerButton(
      key: key,
      primary: primary,
      onPressed: bundle == null
          ? null
          : reviewed
          ? () => _openWriteReview(existing: yourReview)
          : _onAddReviewPressed,
      label: reviewed ? 'Edit Review' : 'Add Review',
      stateKey: reviewed,
    );
  }

  Widget _footerButton({
    Key? key,
    required bool primary,
    required VoidCallback? onPressed,
    required String label,
    IconData? icon,
    Object? stateKey,
    bool busy = false,
  }) {
    final content = busy
        ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: primary ? Colors.white : null,
            ),
          )
        : FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: primary ? 18 : 16),
                  const SizedBox(width: 6),
                ],
                Text(label, maxLines: 1),
              ],
            ),
          );
    final child = StateSwap(stateKey: stateKey ?? label, child: content);
    if (primary) {
      return FilledButton(
        key: key,
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14),
        ),
        onPressed: onPressed,
        child: child,
      );
    }
    return OutlinedButton(
      key: key,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w700,
        ),
      ),
      onPressed: onPressed,
      child: child,
    );
  }

  /// "Shalini and 5 others are asking for a review" — naming the most
  /// recent person you follow who asked (or you), counting everyone else.
  String _seekersTitle(List<PublicUser> seekers, int communityCount) {
    final total = seekers.length + communityCount;
    if (seekers.isEmpty) {
      return '$communityCount ${communityCount == 1 ? 'person is' : 'people are'} asking for a review';
    }
    final first = seekers.first;
    final others = total - 1;
    if (first.isSelf) {
      return others == 0
          ? "You're asking for a review"
          : 'You and $others other${others == 1 ? '' : 's'} are asking for a review';
    }
    return others == 0
        ? '${first.displayName} is asking for a review'
        : '${first.displayName} and $others other${others == 1 ? '' : 's'} are asking for a review';
  }

  /// A plain line (not a card, so it isn't mistaken for a review) that
  /// opens to list who's asking — led by the photo of whoever it names (a
  /// group icon when it's only the community).
  Widget _buildSeekingReviewersDropdown(List<PublicUser> seekers, int communityCount) {
    final lead = seekers.isEmpty ? null : seekers.first;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _seekersExpanded = !_seekersExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: AppTheme.secondaryBackground,
                    backgroundImage: lead != null && lead.profilePhoto.isNotEmpty
                        ? NetworkImage(lead.profilePhoto)
                        : null,
                    child: lead == null
                        ? Icon(Icons.groups_outlined, color: AppTheme.secondaryText, size: 18)
                        : lead.profilePhoto.isEmpty
                            ? const Icon(Icons.person, color: AppTheme.tertiary, size: 16)
                            : null,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _seekersTitle(seekers, communityCount),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText,
                      ),
                    ),
                  ),
                  Icon(
                    _seekersExpanded
                        ? Icons.keyboard_arrow_up
                        : Icons.keyboard_arrow_down,
                    color: AppTheme.secondaryText,
                  ),
                ],
              ),
            ),
          ),
          // Everyone named is someone you follow (or you), so no Follow
          // buttons; a plain tap, like the card's own, opens their profile.
          if (_seekersExpanded)
            ...seekers.map(
              (u) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _openProfile(u.id),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: AppTheme.secondaryBackground,
                    backgroundImage: u.profilePhoto.isNotEmpty
                        ? NetworkImage(u.profilePhoto)
                        : null,
                    child: u.profilePhoto.isEmpty
                        ? const Icon(Icons.person)
                        : null,
                  ),
                  title: Text(u.displayName),
                  subtitle: Text(
                    '@${u.userName}',
                    style: TextStyle(color: AppTheme.secondaryText),
                  ),
                ),
              ),
            ),
          // People you don't follow are only counted, not named.
          if (_seekersExpanded && communityCount > 0)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppTheme.secondaryBackground,
                child: Icon(Icons.groups_outlined, color: AppTheme.secondaryText),
              ),
              title: Text(
                seekers.isEmpty
                    ? '$communityCount ${communityCount == 1 ? 'person' : 'people'} from the community'
                    : '$communityCount other${communityCount == 1 ? '' : 's'} from the community',
              ),
              subtitle: Text(
                "People you don't follow who have asked for a review",
                style: TextStyle(color: AppTheme.secondaryText),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _loadAiSummary() async {
    setState(() => _aiSummaryLoading = true);
    final session = context.read<SessionController>();
    if (session.isGuest) {
      await _loadGuestAiSummary(session);
      return;
    }
    final result = await session.apiService.getProductAiSummary(session.token, _productId);
    if (!mounted) return;
    setState(() {
      _aiSummaryLoading = false;
      _aiSummary = result;
    });
  }

  /// Guests get the full stored summary, for a limited number of products.
  /// Past the limit nothing is fetched at all.
  Future<void> _loadGuestAiSummary(SessionController session) async {
    final quota = await GuestQuota.aiSummary.check(_productId);
    if (!mounted) return;
    if (!quota.allowed) {
      setState(() {
        _aiSummaryLoading = false;
        _aiQuotaReached = true;
        _aiQuotaUsed = quota.used;
      });
      return;
    }
    final result = await session.apiService.getPublicAiSummary(_productId);
    var used = quota.used;
    // Only a summary actually shown counts against the limit.
    if (result != null && !result.isEmpty) {
      used = await GuestQuota.aiSummary.record(_productId);
    }
    if (!mounted) return;
    setState(() {
      _aiSummaryLoading = false;
      _aiSummary = result;
      _aiQuotaUsed = used;
    });
  }

  Future<void> _refreshAiSummarySection(String target) async {
    setState(() {
      if (target == 'community') _communityRefreshing = true;
      if (target == 'internet') _internetRefreshing = true;
    });
    final session = context.read<SessionController>();
    final result = await session.apiService.refreshProductAiSummary(
      session.token,
      _productId,
      target,
    );
    if (!mounted) return;
    setState(() {
      if (target == 'community') _communityRefreshing = false;
      if (target == 'internet') _internetRefreshing = false;
      if (result != null) _aiSummary = result;
    });
  }

  Widget _buildAiSummaryTab() {
    if (context.read<SessionController>().isGuest && !_aiSummaryLoading) {
      final guestTab = _buildGuestAiSummaryTab();
      if (guestTab != null) return guestTab;
    }
    if (_aiSummaryLoading && _aiSummary == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            const TextLinesSkeleton(lines: 5),
            const SizedBox(height: 14),
            Text(
              "We're fetching the details — this can take up to a minute the "
              'first time.',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
            ),
          ],
        ),
      );
    }

    final summary = _aiSummary;
    if (summary == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          children: [
            Text(
              "Couldn't load the AI summary. Please try again.",
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
            ),
            const SizedBox(height: 8),
            TextButton(onPressed: _loadAiSummary, child: const Text('Retry')),
          ],
        ),
      );
    }

    final isGuest = context.read<SessionController>().isGuest;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isGuest) _guestAiQuotaStrip(),
        _buildCommunitySummarySection(summary),
        const SizedBox(height: 16),
        _buildInternetSummarySection(summary),
        if (isGuest) ...[
          const SizedBox(height: 16),
          _guestUnlimitedCard(),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  /// Guest-only states of the AI Summary tab, or null to fall through to
  /// the regular one (which adds [_guestAiQuotaStrip] and the login card).
  Widget? _buildGuestAiSummaryTab() {
    const limit = AppConfig.guestAiSummaryLimit;
    if (_aiQuotaReached) {
      return Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 40),
        child: LockedPreview(
          placeholder: _guestProsConsSkeleton(),
          card: LoginPromptCard(
            title: "You've used all $limit AI summaries",
            message: 'Log in to see AI summaries for every product.',
            buttonLabel: 'Log in to keep reading',
            onPressed: () => requireLogin(context, title: 'Log in for unlimited AI summaries'),
          ),
        ),
      );
    }
    final summary = _aiSummary;
    if (summary == null || !summary.isEmpty) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 40),
      child: Column(
        children: [
          Text(
            'No AI summary for this product yet.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
          ),
          const SizedBox(height: 16),
          _guestUnlimitedCard(),
        ],
      ),
    );
  }

  Widget _guestUnlimitedCard() {
    return LoginPromptCard(
      showLock: false,
      title: 'Log in for unlimited AI summaries',
      message: 'See the full AI summary for every product, with no limit.',
      buttonLabel: 'Log in',
      onPressed: () => requireLogin(context, title: 'Log in for unlimited AI summaries'),
    );
  }

  Widget _guestAiQuotaStrip() {
    const limit = AppConfig.guestAiSummaryLimit;
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.alternate,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              'AI summaries: $_aiQuotaUsed of $limit used',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: AppTheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          for (var i = 0; i < limit; i++)
            Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(left: 4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < _aiQuotaUsed ? AppTheme.secondary : AppTheme.surface,
                border: Border.all(color: AppTheme.secondary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _guestProsConsSkeleton() {
    Widget bar(double widthFactor) => FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: widthFactor,
          child: Container(
            height: 10,
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              color: AppTheme.separator,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        );
    return Container(
      height: 280,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [bar(0.5), bar(0.9), bar(0.8), bar(0.85), bar(0.3), bar(0.9), bar(0.7)],
      ),
    );
  }

  /// Guest preview: the reviews beyond the few shown, as blurred skeletons
  /// under a login prompt. Nothing real is behind the blur.
  Widget _buildLockedReviews(ProductReviewsBundle bundle) {
    final count = bundle.lockedCount;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: LockedPreview(
        placeholder: LockedPreview.skeletonReviews(),
        card: LoginPromptCard(
          title: count == 1 ? '1 more review' : '$count more reviews',
          message: 'Log in to read them all and see if anyone you know reviewed this.',
          buttonLabel: 'Log in to see all',
          onPressed: () => requireLogin(context, title: 'Log in to see all reviews'),
        ),
      ),
    );
  }

  /// Guest past their free review limit: every review on this product,
  /// blurred under a login prompt. Nothing real is behind the blur.
  Widget _buildReviewLimitReached(ProductReviewsBundle bundle) {
    const limit = AppConfig.guestReviewLimit;
    final count = bundle.public.length + bundle.lockedCount;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: LockedPreview(
        placeholder: LockedPreview.skeletonReviews(),
        card: LoginPromptCard(
          title: count == 1 ? '1 review on this product' : '$count reviews on this product',
          message: "You've read reviews on $limit products. Log in to read reviews on every product.",
          buttonLabel: 'Log in to read reviews',
          onPressed: () => requireLogin(context, title: 'Log in to read all reviews'),
        ),
      ),
    );
  }

  Widget _buildCommunitySummarySection(ProductAiSummary summary) {
    return AiSummaryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AiSparkleIcon(),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Summary from CircleFinds reviews',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText,
                      ),
                ),
              ),
              const HelpIconButton(
                heroTag: 'ai-summary-community-help',
                size: 18,
                shrinkWrap: true,
                icon: Icons.diversity_3_rounded,
                title: 'Summary from CircleFinds reviews',
                description:
                    "An AI-written summary of what people on CircleFinds say about this product, "
                    "combining reviews from your friends and the wider CircleFinds community. "
                    "It updates as new reviews come in.",
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            summary.communitySummary.isEmpty
                ? 'Not enough CircleFinds reviews yet to summarize.'
                : summary.communitySummary,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: AppTheme.primaryText, height: 1.4),
          ),
          if (summary.communityGeneratedAt != null) ...[
            const SizedBox(height: 8),
            _buildUpdatedRow(
              generatedAt: summary.communityGeneratedAt!,
              refreshAvailable: summary.communityRefreshAvailable,
              refreshing: _communityRefreshing,
              onRefresh: () => _refreshAiSummarySection('community'),
              showAbsolute: _communityDateAbsolute,
              onToggleDate: () => setState(() => _communityDateAbsolute = !_communityDateAbsolute),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildUpdatedRow({
    required DateTime generatedAt,
    required bool refreshAvailable,
    required bool refreshing,
    required VoidCallback onRefresh,
    required bool showAbsolute,
    required VoidCallback onToggleDate,
  }) {
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            onTap: onToggleDate,
            behavior: HitTestBehavior.opaque,
            child: Text(
              'Updated ${showAbsolute ? _formatSummaryDate(generatedAt) : _formatRelativeDate(generatedAt)}',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: AppTheme.secondaryText),
            ),
          ),
        ),
        if (refreshAvailable)
          SizedBox(
            width: 26,
            height: 26,
            child: refreshing
                ? const Padding(
                    padding: EdgeInsets.all(5),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    iconSize: 16,
                    tooltip: 'Refresh',
                    icon: Icon(Icons.refresh_rounded, color: AppTheme.secondaryText),
                    onPressed: onRefresh,
                  ),
          ),
      ],
    );
  }

  Widget _buildInternetSummarySection(ProductAiSummary summary) {
    final internet = summary.internetSummary;
    return AiSummaryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const AiSparkleIcon(),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'From around the internet',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText,
                      ),
                ),
              ),
              const HelpIconButton(
                heroTag: 'ai-summary-internet-help',
                size: 18,
                shrinkWrap: true,
                icon: Icons.public_rounded,
                title: 'From around the internet',
                description:
                    "An AI-written summary of what the rest of the web says about this product: "
                    "expert reviews, ratings on shopping sites, and the pros and cons buyers mention "
                    "most. It isn't based on CircleFinds reviews.",
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (internet.isEmpty)
            Text(
              "Couldn't fetch internet reviews right now.",
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: AppTheme.primaryText, height: 1.4),
            )
          else ...[
            // Overall rating — the one thing worth highlighting at a glance,
            // so it gets its own bold, slightly larger, tinted treatment
            // instead of blending in with the other plain-text fields.
            if (internet.overallRating.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  internet.overallRating,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: AppTheme.secondary,
                      ),
                ),
              ),
            if (internet.expertVerdict.isNotEmpty)
              _buildInternetField('Expert verdict', internet.expertVerdict),
            if (internet.ecommerceRatings.isNotEmpty)
              _buildInternetField('Ratings on e-commerce sites', internet.ecommerceRatings),
            if (internet.pros.isNotEmpty) _buildInternetField('Common pros', internet.pros),
            if (internet.cons.isNotEmpty) _buildInternetField('Common cons', internet.cons),
          ],
          if (summary.internetGeneratedAt != null) ...[
            const SizedBox(height: 4),
            _buildUpdatedRow(
              generatedAt: summary.internetGeneratedAt!,
              refreshAvailable: summary.internetRefreshAvailable,
              refreshing: _internetRefreshing,
              onRefresh: () => _refreshAiSummarySection('internet'),
              showAbsolute: _internetDateAbsolute,
              onToggleDate: () => setState(() => _internetDateAbsolute = !_internetDateAbsolute),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInternetField(String label, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: AppTheme.secondary,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: AppTheme.primaryText, height: 1.4),
          ),
        ],
      ),
    );
  }

  static const _summaryMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _formatSummaryDate(DateTime dt) {
    final local = dt.toLocal();
    return '${_summaryMonths[local.month - 1]} ${local.day}, ${local.year}';
  }

  /// Default reading for "Updated ..." — tapping the text swaps to the
  /// absolute date from [_formatSummaryDate] instead.
  String _formatRelativeDate(DateTime dt) {
    // Count calendar days, not elapsed 24h periods — otherwise something
    // from yesterday afternoon still reads "today" this morning. UTC dates
    // keep a DST change from shaving an hour off the difference.
    final local = dt.toLocal();
    final now = DateTime.now();
    final days = DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(local.year, local.month, local.day))
        .inDays;

    if (days < 1) return 'today';
    if (days == 1) return 'yesterday';
    if (days < 7) return '$days days ago';

    if (days < 28) {
      final weeks = days ~/ 7;
      return weeks == 1 ? '1 week ago' : '$weeks weeks ago';
    }

    final months = days ~/ 30;
    return months <= 1 ? '1 month ago' : '$months months ago';
  }

  bool _looksLikeReferralLink(String text) =>
      RegExp(r'^https?://', caseSensitive: false).hasMatch(text.trim());

  void _copyReferralCode(String code) {
    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showToast('Coupon code copied', icon: Icons.copy_rounded);
  }

  /// Shown under a review's comment when the reviewer pasted a referral
  /// link or coupon code — which one it is gets inferred from its shape.
  /// [heroTagSuffix] (a review id) keeps each card's help-icon Hero tag
  /// unique, since several may be visible on screen at once.
  Widget _buildReferralInfoRow(String referralInfo, {required String heroTagSuffix}) {
    final trimmed = referralInfo.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    const compactIconButtonStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      minimumSize: WidgetStatePropertyAll(Size(26, 26)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    final Widget leading;
    final Widget helpIcon;
    if (_looksLikeReferralLink(trimmed)) {
      leading = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.link_rounded, size: 15, color: AppTheme.primary),
          const SizedBox(width: 4),
          InkWell(
            onTap: () => openExternalLink(trimmed),
            child: Text(
              'Referral Link',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.primary,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.underline,
                  ),
            ),
          ),
        ],
      );
      helpIcon = HelpIconButton(
        heroTag: 'referral-link-help-$heroTagSuffix',
        icon: Icons.card_giftcard_rounded,
        title: 'What is this referral link?',
        description:
            "This is a referral link your friend shared for this product. Using it may get you an offer, "
            "and might earn them a bonus too, if the brand offers one.",
        size: 16,
      );
    } else {
      leading = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.local_offer_rounded, size: 15, color: AppTheme.primary),
          const SizedBox(width: 4),
          Text(
            'Coupon Code: ',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppTheme.primaryText,
                  fontWeight: FontWeight.w700,
                ),
          ),
          Flexible(
            child: Text(
              trimmed,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppTheme.primaryText,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy_rounded, size: 15),
            tooltip: 'Copy',
            onPressed: () => _copyReferralCode(trimmed),
          ),
        ],
      );
      helpIcon = HelpIconButton(
        heroTag: 'referral-code-help-$heroTagSuffix',
        icon: Icons.local_offer_rounded,
        title: 'What is this coupon code?',
        description:
            "This is a coupon code your friend shared for this product. You might get a discount using "
            "it, and they might get a referral bonus too, if the brand offers one.",
        size: 16,
      );
    }

    final content = Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [Flexible(child: leading), helpIcon],
    );

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: IconButtonTheme(
        data: const IconButtonThemeData(style: compactIconButtonStyle),
        child: content,
      ),
    );
  }

  Widget _buildActionsRow({
    required bool likedByViewer,
    required int likeCount,
    required bool likeBusy,
    VoidCallback? onToggleLike,
    required VoidCallback onOpenLikes,
    required VoidCallback onShare,
    VoidCallback? onMore,
  }) {
    const iconButtonStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      minimumSize: WidgetStatePropertyAll(Size(32, 32)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    // Three equal-width sections, one action centered in each — rather than
    // clustering all three in the middle or stretching them to the card's
    // edges. [onMore] opens the review's ⋮ action sheet; null hides it.
    return IconButtonTheme(
      data: const IconButtonThemeData(style: iconButtonStyle),
      child: Row(
        children: [
          Expanded(
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    style: iconButtonStyle,
                    // Pops between outline and filled heart on like/unlike.
                    icon: StateSwap(
                      stateKey: likedByViewer,
                      child: Icon(
                        likedByViewer ? Icons.favorite : Icons.favorite_border,
                        size: 18,
                        color: onToggleLike == null
                            ? AppTheme.secondaryText
                            : (likedByViewer
                                  ? Colors.red
                                  : AppTheme.secondaryText),
                      ),
                    ),
                    tooltip: 'Like',
                    onPressed: likeBusy ? null : onToggleLike,
                  ),
                  const SizedBox(width: 4),
                  GestureDetector(
                    onTap: likeCount > 0 ? onOpenLikes : null,
                    child: Text(
                      '$likeCount',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.secondaryText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: IconButton(
                style: iconButtonStyle,
                icon: Icon(
                  Icons.ios_share,
                  size: 18,
                  color: AppTheme.secondaryText,
                ),
                tooltip: 'Share',
                onPressed: onShare,
              ),
            ),
          ),
          Expanded(
            child: Center(
              child: onMore != null
                  ? IconButton(
                      style: iconButtonStyle,
                      icon: Icon(
                        Icons.more_vert,
                        size: 18,
                        color: AppTheme.secondaryText,
                      ),
                      tooltip: 'More options',
                      onPressed: onMore,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showYourReviewActions(ReviewSummary yourReview) async {
    if (yourReview.isUseMark) {
      final action = await showActionSheet<String>(
        context,
        title: 'On your list',
        items: const [
          ActionSheetItem(value: 'review', icon: Icons.rate_review_outlined, label: 'Write a Review'),
          ActionSheetItem(value: 'remove', icon: Icons.remove_circle_outline, label: 'Remove from My List', destructive: true),
        ],
      );
      if (!mounted) return;
      if (action == 'review') _openWriteReview();
      if (action == 'remove') _toggleUse();
      return;
    }
    final action = await showActionSheet<String>(
      context,
      title: 'Your review',
      items: const [
        ActionSheetItem(value: 'edit', icon: Icons.edit_outlined, label: 'Edit Review'),
        ActionSheetItem(value: 'delete', icon: Icons.delete_outline, label: 'Delete Review', destructive: true),
      ],
    );
    if (!mounted) return;
    if (action == 'edit') _openWriteReview(existing: yourReview);
    if (action == 'delete') _deleteYourReview(yourReview);
  }

  /// The ⋮ sheet on someone else's review, titled with whose it is.
  Future<void> _showReviewActions(ReviewSummary review) async {
    final displayName = review.ownerName.isNotEmpty
        ? review.ownerName
        : review.ownerUserName;
    final action = await showActionSheet<String>(
      context,
      title: "$displayName's review",
      items: [
        ActionSheetItem(
          value: 'like',
          icon: review.likedByViewer ? Icons.favorite : Icons.favorite_border,
          label: review.likedByViewer ? 'Unlike Review' : 'Like Review',
        ),
        const ActionSheetItem(value: 'share', icon: Icons.ios_share, label: 'Share Review'),
        const ActionSheetItem(value: 'profile', icon: Icons.person_outline, label: 'View Profile'),
        if (review.reviewText.isNotEmpty)
          const ActionSheetItem(value: 'copy', icon: Icons.copy_outlined, label: 'Copy Review Text'),
        const ActionSheetItem(value: 'report_review', icon: Icons.flag_outlined, label: 'Report This Review'),
        const ActionSheetItem(value: 'report_user', icon: Icons.person_off_outlined, label: 'Report This User'),
        const ActionSheetItem(value: 'block', icon: Icons.block, label: 'Block This User', destructive: true),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'like':
        if (!_likeBusyIds.contains(review.id)) _toggleLike(review);
      case 'share':
        _shareReview(review, isOwnReview: false);
      case 'profile':
        _openProfile(review.ownerId);
      case 'copy':
        Clipboard.setData(ClipboardData(text: review.reviewText));
        ScaffoldMessenger.of(context).showToast('Review copied', icon: Icons.copy_rounded);
      case 'report_review':
        final objectId = int.tryParse(review.id);
        if (objectId == null) return;
        showReportDialog(
          context,
          contentType: 'review',
          objectId: objectId,
          title: 'Report this review?',
        );
      case 'report_user':
        showReportDialog(
          context,
          contentType: 'user',
          objectId: review.ownerId,
          title: 'Report @${review.ownerUserName}',
        );
      case 'block':
        final blocked = await confirmAndBlockUser(
          context,
          userId: review.ownerId,
          userName: review.ownerUserName,
        );
        // Their reviews drop out of the list once blocked.
        if (blocked && mounted) _loadReviews();
    }
  }

  /// A review card's header: photo and name. [_buildReviewMetaRow] and the
  /// review text go full-width underneath. [onTap] covers just the photo
  /// and name, not the empty space after them.
  Widget _buildReviewHeader({
    required String name,
    required String photo,
    required Color avatarColor,
    VoidCallback? onTap,
  }) {
    return Row(
      children: [
        Flexible(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: avatarColor,
                  backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
                  child: photo.isEmpty
                      ? const Icon(Icons.person, color: AppTheme.tertiary, size: 18)
                      : null,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryText,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildYourReviewSection(ReviewSummary yourReview) {
    final session = context.read<SessionController>();
    final me = session.user;
    final displayName = (me?.displayName.isNotEmpty ?? false)
        ? me!.displayName
        : 'You';
    final photo = me?.profilePhoto ?? '';

    if (yourReview.isUseMark) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: _buildUseMarkTile(
          name: displayName,
          photo: photo,
          // Removing the mark lives here.
          trailing: IconButton(
            icon: const Icon(Icons.more_vert, size: 20),
            visualDensity: VisualDensity.compact,
            tooltip: 'More',
            onPressed: () => _showYourReviewActions(yourReview),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.secondaryBackground,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildReviewHeader(
              name: displayName,
              photo: photo,
              avatarColor: AppTheme.surface,
            ),
            const SizedBox(height: 8),
            _buildReviewMetaRow(yourReview.rating, yourReview.createdAt),
            if (yourReview.reviewText.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                yourReview.reviewText,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AppTheme.primaryText),
              ),
            ],
            _buildReferralInfoRow(yourReview.referralInfo, heroTagSuffix: yourReview.id),
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 2),
            _buildActionsRow(
              likedByViewer: false,
              likeCount: yourReview.likeCount,
              likeBusy: false,
              onToggleLike: null,
              onOpenLikes: () => _openLikes(yourReview),
              onShare: () => _shareReview(yourReview, isOwnReview: true),
              onMore: () => _showYourReviewActions(yourReview),
            ),
          ],
        ),
      ),
    );
  }

  /// [showFollow] puts a Follow button beside each reviewer's name — for
  /// the friends-of-friends and community sections, whose reviewers are
  /// all public accounts the viewer doesn't follow yet.
  ///
  /// "I use this" marks aren't reviews, so they sit above the title, the
  /// reviews themselves under it.
  Widget _buildSection({
    required String title,
    required List<ReviewSummary> reviews,
    bool showFollow = false,
  }) {
    final useMarks = reviews.where((review) => review.isUseMark);
    final realReviews = reviews.where((review) => !review.isUseMark).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...useMarks.map((review) => _buildReviewTile(review, showFollow: showFollow)),
          if (realReviews.isNotEmpty) ...[
            if (useMarks.isNotEmpty) const SizedBox(height: 10),
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppTheme.primaryText,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            ...realReviews.map((review) => _buildReviewTile(review, showFollow: showFollow)),
          ],
        ],
      ),
    );
  }

  Future<void> _followReviewer(int userId) async {
    final session = context.read<SessionController>();
    setState(() => _followBusyIds.add(userId));
    final status = await session.apiService.followUser(session.token, userId);
    if (!mounted) return;
    setState(() {
      _followBusyIds.remove(userId);
      if (status != null) _followStatusOverrides[userId] = status;
    });
  }

  /// Compact Follow → Following/Requested button for someone the viewer
  /// doesn't follow (review cards, the seekers list), sharing follow state
  /// with the rest of the page. [followsMe] makes it read "Follow Back".
  Widget _buildReviewFollowButton(int userId, {bool followsMe = false}) {
    final followStatus = _followStatusOverrides[userId];
    final showFollowing = followStatus != null;
    final busy = _followBusyIds.contains(userId);
    final style = ButtonStyle(
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)),
      minimumSize: const WidgetStatePropertyAll(Size(0, 28)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
    );
    return StateSwap(
      stateKey: (followStatus, busy),
      child: showFollowing
          ? OutlinedButton(
              style: style,
              onPressed: null,
              child: Text(followStatus == 'pending' ? 'Requested' : 'Following'),
            )
          : FilledButton(
              style: style,
              onPressed: busy ? null : () => _followReviewer(userId),
              child: busy
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : Text(followsMe ? 'Follow Back' : 'Follow'),
            ),
    );
  }

  Widget _buildReviewTile(ReviewSummary review, {bool showFollow = false}) {
    final displayName = review.ownerName.isNotEmpty
        ? review.ownerName
        : review.ownerUserName;
    final isGuest = context.read<SessionController>().isGuest;
    final currentUserId = context.read<SessionController>().user?.id;
    final isOwnReview =
        currentUserId != null && currentUserId == review.ownerId;
    final busy = _likeBusyIds.contains(review.id);
    if (review.isUseMark) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _buildUseMarkTile(
          name: displayName,
          photo: review.ownerProfilePhoto,
          via: review.viaUserDisplayName,
          onTap: () => _openProfile(review.ownerId),
          trailing: showFollow && !isOwnReview ? _buildReviewFollowButton(review.ownerId) : null,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      // A Material, not Ink: Ink paints onto the page's own Material, which
      // inside the tab slide / page fade transforms put the card's
      // background in the wrong place (a stray box lower on the page).
      child: Material(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _buildReviewHeader(
                      name: displayName,
                      photo: review.ownerProfilePhoto,
                      avatarColor: AppTheme.surface,
                      onTap: () => _openProfile(review.ownerId),
                    ),
                  ),
                  if (showFollow && !isOwnReview) ...[
                    const SizedBox(width: 8),
                    _buildReviewFollowButton(review.ownerId),
                  ],
                ],
              ),
              if (review.viaUserDisplayName != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    "${review.viaUserDisplayName}'s friend",
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              const SizedBox(height: 8),
              _buildReviewMetaRow(review.rating, review.createdAt),
              if (review.reviewText.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  review.reviewText,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: AppTheme.primaryText),
                ),
              ],
              _buildReferralInfoRow(
                review.referralInfo,
                heroTagSuffix: review.id,
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 2),
              _buildActionsRow(
                likedByViewer: review.likedByViewer,
                likeCount: review.likeCount,
                likeBusy: busy,
                onToggleLike: () => _toggleLike(review),
                onOpenLikes: () => _openLikes(review),
                onShare: () => _shareReview(review, isOwnReview: isOwnReview),
                onMore: isOwnReview || isGuest
                    ? null
                    : () => _showReviewActions(review),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// An "I use this" mark: just who uses it, in one compact row — no
  /// stars, text, likes or sharing, since there's no review to act on.
  Widget _buildUseMarkTile({
    required String name,
    required String photo,
    String? via,
    VoidCallback? onTap,
    Widget? trailing,
  }) {
    final textTheme = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.secondaryBackground,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, trailing == null ? 12 : 4, 8),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: AppTheme.surface,
                      backgroundImage: photo.isNotEmpty ? NetworkImage(photo) : null,
                      child: photo.isEmpty ? const Icon(Icons.person, color: AppTheme.tertiary, size: 16) : null,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(
                              style: textTheme.bodyMedium?.copyWith(color: AppTheme.primaryText),
                              children: [
                                TextSpan(text: name, style: const TextStyle(fontWeight: FontWeight.w700)),
                                const TextSpan(text: ' uses this'),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (via != null)
                            Text("$via's friend", style: textTheme.labelMedium),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 8), trailing],
          ],
        ),
      ),
    );
  }

  /// Overall rating under the title — every review on CircleFinds, kept on
  /// the product by the backend. Hidden until the product has a review.
  /// "Details look wrong? Edit" — under the title, for a product the user
  /// just added from a pasted link.
  Widget _buildEditDetailsPrompt() {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            "Name or photo doesn't look right?",
            style: textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
          ),
          TextButton.icon(
            onPressed: _editProductDetails,
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: const Text('Edit details'),
          ),
        ],
      ),
    );
  }

  /// The rating, with Ask Review beside it — always, however the page was
  /// reached ("I use this" and Add Review are in the footer).
  List<Widget> _buildInlineActions(ProductReviewsBundle bundle) {
    final asked = bundle.alreadyAskedForReview;
    return [
      Row(
        children: [
          Expanded(child: _buildRatings(bundle)),
          _pill(
            key: _askButtonKey,
            label: asked ? 'Asked ✓' : 'Ask Review',
            icon: asked ? null : Icons.forum_outlined,
            filled: false,
            done: asked,
            busy: _askingReview,
            onTap: _onAskReviewPressed,
          ),
        ],
      ),
    ];
  }

  /// A small rounded action button: [filled] in the theme color for the
  /// lead action, outlined otherwise, or greyed when [done].
  Widget _pill({
    Key? key,
    required String label,
    IconData? icon,
    required bool filled,
    bool done = false,
    bool busy = false,
    EdgeInsetsGeometry padding = const EdgeInsets.only(top: 8, left: 8),
    required VoidCallback onTap,
  }) {
    final background = done
        ? AppTheme.alternate
        : filled
        ? AppTheme.primary
        : Colors.transparent;
    final color = done
        ? AppTheme.primaryText
        : filled
        ? Theme.of(context).colorScheme.onPrimary
        : AppTheme.primary;
    return Padding(
      padding: padding,
      child: Material(
        key: key,
        color: background,
        shape: StadiumBorder(
          side: BorderSide(color: done ? AppTheme.alternate : AppTheme.primary, width: 1.5),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy || _bundle == null ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: color,
                    ),
                  )
                else if (icon != null)
                  Icon(icon, size: 16, color: color),
                if (busy || icon != null) const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRatings(ProductReviewsBundle bundle) {
    final average = bundle.averageRating;
    final count = bundle.reviewCount;
    if (average == null || count == 0) return const SizedBox.shrink();

    // Stars fill to the nearest half; the number shows the exact average.
    final halves = (average * 2).round();
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          Text(
            average.toStringAsFixed(1),
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: AppTheme.primaryText,
            ),
          ),
          const SizedBox(width: 6),
          for (var i = 0; i < 5; i++)
            Icon(
              halves >= (i + 1) * 2
                  ? Icons.star_rounded
                  : halves == i * 2 + 1
                  ? Icons.star_half_rounded
                  : Icons.star_outline_rounded,
              color: AppTheme.star,
              size: 20,
            ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              count == 1 ? '1 review' : '$count reviews',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(
                color: AppTheme.secondaryText,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  /// Five stars filled to [rating] (to the nearest half), then
  /// "· November 2026" for when it was posted, if known.
  Widget _buildReviewMetaRow(double rating, String createdAt) {
    final halves = (rating * 2).round().clamp(0, 10);
    final date = DateTime.tryParse(createdAt)?.toLocal();
    return Row(
      children: [
        // An "I use this" mark has no stars to show.
        if (rating <= 0) ...[
          const Icon(Icons.check_circle_rounded, color: AppTheme.primary, size: 16),
          const SizedBox(width: 4),
          Text(
            'Uses this',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppTheme.primaryText,
              fontWeight: FontWeight.w600,
            ),
          ),
        ] else
        for (var i = 0; i < 5; i++)
          Icon(
            halves >= (i + 1) * 2
                ? Icons.star_rounded
                : halves == i * 2 + 1
                    ? Icons.star_half_rounded
                    : Icons.star_outline_rounded,
            color: AppTheme.star,
            size: 16,
          ),
        if (date != null) ...[
          Text(
            '  ·  ',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
          ),
          Text(
            '${_monthNames[date.month - 1]} ${date.year}',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
          ),
        ],
      ],
    );
  }
}

/// The product photo on a full-width tile with soft corners, filled with
/// the photo's own background color (read from its corners) so the photo
/// and tile read as one card — white when the photo has no plain
/// background. Scaled to fill the tile, so a small photo is as big as a
/// large one.
///
/// Cached (not Image.network) so it's the same image the tapped card already
/// loaded — the Hero flight lands on a ready image instead of a blank one.
class _PhotoTile extends StatefulWidget {
  const _PhotoTile({required this.photo, required this.heroTag});

  final String photo;
  final String? heroTag;

  @override
  State<_PhotoTile> createState() => _PhotoTileState();
}

class _PhotoTileState extends State<_PhotoTile> {
  // Already known if the card this page was opened from read it.
  late Color _background = cachedImageBackgroundColor(widget.photo) ?? Colors.white;
  // The link gave no usable photo: the same placeholder product cards show.
  late bool _failed = widget.photo.isEmpty;

  @override
  void initState() {
    super.initState();
    _readBackground();
  }

  @override
  void didUpdateWidget(_PhotoTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo != widget.photo) {
      _failed = widget.photo.isEmpty;
      _readBackground();
    }
  }

  Future<void> _readBackground() async {
    final photo = widget.photo;
    if (photo.isEmpty) return;
    final color = await imageBackgroundColor(photo, CachedNetworkImageProvider(photo));
    if (!mounted || photo != widget.photo) return;
    setState(() => _background = color ?? Colors.white);
  }

  @override
  Widget build(BuildContext context) {
    // Still in a Hero, so a card's placeholder flies into this one.
    if (_failed) {
      return PhotoHero(
        tag: widget.heroTag,
        child: Container(
          width: double.infinity,
          height: 320,
          decoration: BoxDecoration(
            color: AppTheme.secondaryBackground,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Center(
            child: Icon(
              Icons.shopping_bag_outlined,
              color: AppTheme.tertiary,
              size: 56,
            ),
          ),
        ),
      );
    }
    // The whole tile flies, not just the photo inside it: the card's photo
    // sits on a colored tile too, and flying only the bare photo made that
    // tile vanish at take-off and this one pop in on landing.
    return PhotoHero(
      tag: widget.heroTag,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: double.infinity,
        height: 320,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: _background,
          borderRadius: BorderRadius.circular(20),
        ),
        child: CachedNetworkImage(
          imageUrl: widget.photo,
          width: double.infinity,
          height: double.infinity,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.high,
          // Usually already cached by the card it flew in from: show it at
          // once rather than fading it in again.
          fadeInDuration: Duration.zero,
          placeholder: (context, url) => const Skeleton(
            child: Bone(width: double.infinity, height: double.infinity, radius: 12),
          ),
          errorWidget: (context, error, stackTrace) => const SizedBox.shrink(),
          errorListener: (_) {
            if (mounted && !_failed) setState(() => _failed = true);
          },
        ),
      ),
    );
  }
}
