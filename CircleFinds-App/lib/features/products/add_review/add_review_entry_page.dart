import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/amazon_product.dart';
import '../../../core/models/product_item.dart';
import '../../../core/models/product_suggestion.dart';
import '../../../core/state/session_controller.dart';
import '../../../shared/utils/suggestions_debouncer.dart';
import '../../../shared/utils/url_text_split.dart';
import '../../../shared/widgets/compact_search_field.dart';
import '../../../shared/widgets/feature_help_card.dart';
import '../../../shared/widgets/onboarding_progress_bar.dart';
import '../../../core/config/app_config.dart';
import '../../../shared/widgets/product_search_prompt.dart';
import '../../../shared/widgets/spotlight_tip.dart';
import '../../../shared/widgets/product_suggestion_card.dart';
import '../../../shared/widgets/suggestions_list.dart';
import '../../auth/follow_suggestions_page.dart';
import '../product_detail_page.dart';
import 'manual_product_entry_page.dart';
import 'seek_review_page.dart';
import '../../../shared/utils/primary_scroll_listener.dart';
import '../../../shared/utils/onboarding_step_route.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/utils/toast.dart';
import '../../../shared/widgets/skeleton.dart';

/// Add-Review entry point: search or paste a link, or just browse the
/// catalog — every "Add Review" tap resolves/creates the real Product first
/// (if it isn't one already), then hands off to ProductDetailPage's inline
/// review form. There's no form on this page at all.
class AddReviewEntryPage extends StatefulWidget {
  const AddReviewEntryPage({
    super.key,
    this.onboarding = false,
    this.prefilledProduct,
    this.initialQuery,
  });

  final bool onboarding;

  /// When set, resolved immediately and handed straight to
  /// ProductDetailPage — used by the Amazon fallback detail page, which has
  /// no reason to make the user search again.
  final ResolvedProduct? prefilledProduct;

  /// When set, pre-fills the search field and runs the search immediately —
  /// used by the seeking-reviews carousel, where a seek is just a text
  /// query, not yet resolved.
  final String? initialQuery;

  @override
  State<AddReviewEntryPage> createState() => _AddReviewEntryPageState();
}

class _AddReviewEntryPageState extends State<AddReviewEntryPage>
    with PrimaryScrollListener<AddReviewEntryPage> {
  static const _helpHeroTag = 'add-review-help';
  static const _helpIcon = Icons.favorite_rounded;
  static const _helpTitle = 'Help your friends, add a review';
  static const _helpDescription =
      "Leave a quick rating and review for something you've used — even one review helps your friends decide with confidence.";

  final _query = TextEditingController();
  final _queryFocusNode = FocusNode();
  final _suggestionsDebouncer = SuggestionsDebouncer();

  bool _searching = false;
  final _searchBarKey = GlobalKey();

  bool _resolvingPrefilled = false;
  List<String> _suggestions = [];

  bool _isSearchMode = false;
  List<ProductSuggestion> _items = [];
  bool _loadingItems = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 0;
  int _amazonPage = 1;

  // The "couldn't find it? add it yourself" banner appears after the first
  // scroll-triggered page load (browse or search) — we'd rather surface it
  // early than have someone give up looking and never see it.
  int _loadMoreCount = 0;
  bool _footerBannerDismissed = false;

  bool get _showSuggestions =>
      _queryFocusNode.hasFocus &&
      _query.text.trim().isNotEmpty &&
      _suggestions.isNotEmpty;

  String _keyFor(ProductSuggestion item) => item.id != null
      ? 'id:${item.id}'
      : 'ext:${item.source}:${item.externalId}:${item.title}';

  @override
  void initState() {
    super.initState();
    _query.addListener(_onQueryChanged);
    _queryFocusNode.addListener(_onFocusChanged);
    // Refreshes reviewsCount from the server — keeps onboarding completion
    // state accurate if the user already added a review and came back here
    // (e.g. via the back button from Seek Review), rather than relying on
    // a stale snapshot from whenever the session first loaded.
    context.read<SessionController>().loadCurrentUser();

    final prefilled = widget.prefilledProduct;
    if (prefilled != null) {
      _loadingItems = false;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _resolveAndOpen(
          source: prefilled.source,
          externalId: prefilled.externalId,
          title: prefilled.title,
          description: prefilled.description,
          image: prefilled.image,
          link: prefilled.link,
          openAddReviewForm: true,
        ),
      );
    } else if (widget.initialQuery != null && widget.initialQuery!.isNotEmpty) {
      _query.text = widget.initialQuery!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runSearch();
      });
    } else {
      _loadBrowsePage(page: 0);
      _showIntroTips(helpCard: widget.onboarding);
    }
  }

  @override
  void dispose() {
    _query.removeListener(_onQueryChanged);
    _queryFocusNode.removeListener(_onFocusChanged);
    _queryFocusNode.dispose();
    _suggestionsDebouncer.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  void onPrimaryScroll() {
    if (!hasSinglePrimaryScroll) return;
    final position = scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300) {
      _loadMore();
    }
  }

  void _onQueryChanged() {
    setState(() {});
    if (!_queryFocusNode.hasFocus) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = []);
      return;
    }
    final session = context.read<SessionController>();
    _suggestionsDebouncer.onTextChanged(
      _query.text,
      fetch: (query) =>
          session.apiService.getProductSuggestions(session.token, query),
      onResult: (suggestions) {
        if (!mounted) return;
        setState(() => _suggestions = suggestions);
      },
    );
  }

  void _onFocusChanged() {
    final lostFocus = !_queryFocusNode.hasFocus;
    setState(() {
      if (lostFocus) _suggestions = [];
    });
    // Dismissing the keyboard with something typed is a clear enough signal
    // of intent to search — no need to make the user also tap the icon.
    if (lostFocus && _query.text.trim().isNotEmpty) _runSearch();
  }

  void _selectSuggestion(String suggestion) {
    _queryFocusNode.unfocus();
    _suggestionsDebouncer.cancel();
    _query.text = suggestion;
    setState(() => _suggestions = []);
    _runSearch();
  }

  void _clearSearch() {
    _suggestionsDebouncer.cancel();
    setState(() {
      _query.clear();
      _suggestions = [];
      _isSearchMode = false;
      _loadMoreCount = 0;
      _footerBannerDismissed = false;
    });
    _loadBrowsePage(page: 0);
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _query.text = text;
    _runSearch();
  }

  /// The page before any search: no products at all, just how it works —
  /// people know the product they mean, so a list only tempts scrolling.
  void _loadBrowsePage({required int page}) {
    setState(() {
      _page = page;
      _items = [];
      _hasMore = false;
      _loadingItems = false;
      _loadingMore = false;
    });
  }
  /// First visit: the onboarding help card (if any), then a one-time
  /// spotlight on the search bar — search is how this page works.
  void _showIntroTips({required bool helpCard}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (helpCard && mounted) {
        await showFeatureHelpCard(
          context,
          heroTag: _helpHeroTag,
          icon: _helpIcon,
          title: _helpTitle,
          description: _helpDescription,
          autoDismissAfter: const Duration(seconds: 4),
        );
      }
      await Future.delayed(const Duration(milliseconds: 400));
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      showSpotlightTipOnce(
        context,
        targetKey: _searchBarKey,
        seenKey: AppConfig.addReviewSearchTipSeenKey,
        icon: Icons.search_rounded,
        title: 'Start with a search',
        description: 'Search any product, just like on Amazon or Flipkart. Pick it from the results, then add your review.',
      );
    });
  }


  void _searchFor(String query) {
    _query.text = query;
    _runSearch();
  }


  Future<void> _runSearch() async {
    final rawText = _query.text.trim();
    if (rawText.isEmpty || _searching) return;

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    FocusScope.of(context).unfocus();
    _suggestionsDebouncer.cancel();
    setState(() {
      _searching = true;
      _suggestions = [];
    });

    // A pasted "check this out https://amazon.com/x" names the link, not
    // the leftover words, as the actual product — try that first and only
    // fall back to searching what's left over if it doesn't resolve.
    final split = UrlTextSplit.from(rawText);
    if (split.hasUrl) {
      final result = await session.apiService.searchProductByUrl(
        session.token,
        split.url!,
      );
      if (!mounted) return;
      if (result.isDetailed) {
        setState(() => _searching = false);
        final product = result.detailedProduct!;
        await _resolveAndOpen(
          source: product.source,
          externalId: product.externalId,
          title: product.title,
          description: product.description,
          image: product.image,
          link: product.link,
          // A pasted link lands on the product's page, same as from Search
          // or Ask Review — the review form is one tap away there.
          openAddReviewForm: false,
          fromPastedLink: true,
        );
        return;
      }
      if (split.remainingText.isEmpty) {
        setState(() => _searching = false);
        Navigator.push(
          context,
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (context) => ManualProductEntryPage(
              prefilledLink: split.url!,
              reason: ManualEntryReason.linkFailed,
              onboarding: widget.onboarding,
            ),
          ),
        );
        return;
      }
      // Falls through below to search the leftover text instead.
    }
    final text = split.hasUrl ? split.remainingText : rawText;

    setState(() {
      _isSearchMode = true;
      _loadingItems = true;
      _items = [];
      _loadMoreCount = 0;
      _footerBannerDismissed = false;
    });
    final results = await session.apiService.searchAmazonProducts(
      session.token,
      text,
    );
    if (!mounted) return;
    _amazonPage = 1;
    setState(() {
      _searching = false;
      _loadingItems = false;
      _items = results.map(ProductSuggestion.fromAmazonSearchResult).toList();
      _hasMore = results.isNotEmpty;
    });
    if (results.isEmpty) {
      messenger.showErrorToast('No products found. Try a different search.');
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loadingItems) return;
    setState(() => _loadingMore = true);

    if (_isSearchMode) {
      final session = context.read<SessionController>();
      final query = _query.text.trim();
      final nextPage = _amazonPage + 1;
      final more = await session.apiService.searchAmazonProducts(
        session.token,
        query,
        page: nextPage,
      );
      if (!mounted) return;
      _amazonPage = nextPage;
      setState(() {
        _loadingMore = false;
        _items = [
          ..._items,
          ...more.map(ProductSuggestion.fromAmazonSearchResult),
        ];
        _hasMore = more.isNotEmpty;
        _loadMoreCount++;
      });
    } else {
      _loadBrowsePage(page: _page + 1);
      if (mounted) setState(() => _loadMoreCount++);
    }
  }

  ProductItem _toProductItem(int id, String title, String photo, String link) =>
      ProductItem(
        id: '$id',
        productId: '$id',
        title: title,
        link: link,
        photo: photo,
        rating: 0,
        review: '',
        ownerId: 0,
        ownerUserName: '',
        profileLink: '',
      );

  void _openProduct(
    int id,
    String title,
    String photo,
    String link, {
    required bool openAddReviewForm,
    String? heroTag,
    bool fromPastedLink = false,
    Future<int?> Function()? resolveProduct,
  }) {
    Navigator.push(
      context,
      FadeThroughRoute(
        builder: (context) => ProductDetailPage(
          product: _toProductItem(id, title, photo, link),
          openAddReviewForm: openAddReviewForm,
          onboarding: widget.onboarding,
          fromPastedLink: fromPastedLink,
          heroTag: heroTag,
          resolveProduct: resolveProduct,
        ),
      ),
    );
  }

  Future<void> _resolveAndOpen({
    required String source,
    required String externalId,
    required String title,
    String description = '',
    required String image,
    required String link,
    required bool openAddReviewForm,
    String? heroTag,
    bool fromPastedLink = false,
  }) async {
    setState(() => _resolvingPrefilled = true);

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final resolved = await session.apiService.resolveProductWithStatus(
      session.token,
      source: source,
      externalId: externalId,
      title: title,
      description: description,
      image: image,
      link: link,
    );

    if (!mounted) return;
    setState(() => _resolvingPrefilled = false);

    final productId = resolved?.id;
    if (productId == null) {
      messenger.showErrorToast('Could not add this product. Try again.');
      return;
    }
    _openProduct(
      productId,
      title,
      image,
      link,
      openAddReviewForm: openAddReviewForm,
      heroTag: heroTag,
      fromPastedLink: fromPastedLink && resolved!.created,
    );
  }

  /// Tapping the card itself (image/title) just opens the product page;
  /// tapping its "Add Review" button opens it with the review form already
  /// expanded — same distinction as seek_requests_page.dart.
  String _photoHeroTag(ProductSuggestion item) =>
      'add-review/photo-${_keyFor(item)}';

  void _openItem(
    ProductSuggestion item, {
    required bool openAddReviewForm,
  }) {
    // A store result not in the catalog yet opens right away too — the
    // product page saves it there behind its skeleton.
    final session = context.read<SessionController>();
    _openProduct(
      item.id ?? 0,
      item.title,
      item.photo,
      item.link,
      openAddReviewForm: openAddReviewForm,
      heroTag: _photoHeroTag(item),
      resolveProduct: item.id != null
          ? null
          : () => session.apiService.resolveProduct(
                session.token,
                source: item.source,
                externalId: item.externalId,
                title: item.title,
                image: item.photo,
                link: item.link,
              ),
    );
  }

  void _addProductYourself() {
    Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => ManualProductEntryPage(
          reason: ManualEntryReason.notFound,
          onboarding: widget.onboarding,
        ),
      ),
    );
  }

  // Onboarding's "Add Later" escape hatch — skips straight to the next
  // (and now final) mandatory step instead of forcing a review to unlock
  // it, same destination a successful onboarding review submission uses.
  void _skipAddReview() {
    Navigator.of(context).pushAndRemoveUntil(
      OnboardingStepRoute(
        builder: (context) => const SeekReviewPage(onboarding: true),
      ),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('What do you want to review?'),
          automaticallyImplyLeading: false,
          // Matches when [leading] below is null (the tab root).
          titleSpacing: widget.onboarding || ModalRoute.of(context)?.isFirst == false
              ? null
              : AppTheme.rootTitleSpacing,
          actions: const [
            HelpIconButton(
              heroTag: _helpHeroTag,
              icon: _helpIcon,
              title: _helpTitle,
              description: _helpDescription,
            ),
          ],
          // If this page was pushed directly (onboarding, or the Amazon
          // fallback CTA), show a back/close icon that pops it. During
          // onboarding a review is mandatory, so there's no "skip" action —
          // just a way back to the preceding Follow Suggestions step (from
          // there, sign the user out), whether that's an actual pop (reached
          // via a live push) or a replacement (reached directly as the app's
          // root on a resumed launch, with nothing to pop to). If it's showing
          // as the "Add Review" tab root (no pop target), show a back arrow to
          // the Home tab instead.
          leading: widget.onboarding
              ? IconButton(
                  icon: const BackButtonIcon(),
                  onPressed: () {
                    if (Navigator.canPop(context)) {
                      Navigator.pop(context);
                    } else {
                      Navigator.of(context).pushReplacement(
                        OnboardingStepRoute(
                          backward: true,
                          builder: (context) => const FollowSuggestionsPage(),
                        ),
                      );
                    }
                  },
                )
              // This page's own route, not Navigator.canPop: that is also
              // true for the tab root while a product page is pushed on top.
              : (ModalRoute.of(context)?.isFirst == false
                    ? IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(context),
                      )
                    : null),
          bottom: widget.onboarding
              ? const OnboardingProgressBar(step: 2, totalSteps: 3)
              : null,
        ),
        body: _resolvingPrefilled
            ? const Center(child: CircularProgressIndicator())
            : SafeArea(
                child: Column(
                  children: [
                    // The banner floats over the grid's bottom edge rather
                    // than sitting in its own opaque strip below it.
                    Expanded(
                      child: Stack(
                        children: [
                          _buildGrid(_buildSearchSlivers()),
                          // Always mounted so it can slide up into view
                          // (and back down when dismissed) instead of popping.
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: IgnorePointer(
                              ignoring: !_showCouldntFindBanner,
                              child: AnimatedSlide(
                                offset: _showCouldntFindBanner
                                    ? Offset.zero
                                    : const Offset(0, 1.2),
                                duration: const Duration(milliseconds: 280),
                                curve: Curves.easeOutCubic,
                                child: AnimatedOpacity(
                                  opacity: _showCouldntFindBanner ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
                                  child: _buildCouldntFindBanner(),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onboarding)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, AppTheme.bottomActionsInset),
                        child: TextButton(
                          onPressed: _skipAddReview,
                          child: const Text('Add Later'),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  bool get _showCouldntFindBanner =>
      _loadMoreCount >= 1 && !_footerBannerDismissed;

  Widget _buildCouldntFindBanner() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.secondaryBackground,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [
            BoxShadow(
              color: Color(0x261F1A10),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Couldn't find the product?",
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppTheme.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  GestureDetector(
                    onTap: _addProductYourself,
                    child: Text(
                      'Add product details yourself',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: Icon(
                Icons.close,
                size: 18,
                color: AppTheme.secondaryText,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              onPressed: () => setState(() => _footerBannerDismissed = true),
            ),
          ],
        ),
      ),
    );
  }

  /// The search-first top of the page (the question is the app bar's
  /// title): what the search covers, the search bar
  /// (pinned while the products scroll), then suggestions as you type and
  /// quick example searches.
  List<Widget> _buildSearchSlivers() {
    return [
      const SliverToBoxAdapter(
        child: ProductSearchHeading(),
      ),
      SliverPinnedSearchBar(
        child: RotatingSearchHint(
          key: _searchBarKey,
          builder: (context, hint) => CompactSearchField(
            controller: _query,
            focusNode: _queryFocusNode,
            hintText: hint,
            onSubmitted: (_) => _runSearch(),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_query.text.isNotEmpty)
                  CompactSearchField.compactIconButton(
                    icon: Icons.clear,
                    onPressed: _clearSearch,
                  ),
                CompactSearchField.compactIconButton(
                  icon: Icons.content_paste,
                  tooltip: 'Paste',
                  onPressed: _pasteFromClipboard,
                ),
                _searching
                    ? const Padding(
                        padding: EdgeInsets.all(8),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : CompactSearchField.compactIconButton(
                        icon: Icons.search,
                        onPressed: _runSearch,
                      ),
              ],
            ),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedSuggestionsList(
                visible: _showSuggestions,
                suggestions: _suggestions,
                onTap: _selectSuggestion,
                padding: const EdgeInsets.only(top: 8),
              ),
            ],
          ),
        ),
      ),
      if (!_isSearchMode && _query.text.isEmpty)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: QuickSearchChips(onSelected: _searchFor),
          ),
        ),
    ];
  }

  // The heading scrolls away with the grid; the search bar in [header]
  // stays pinned at the top.
  Widget _buildGrid(List<Widget> header) {
    if (_loadingItems) {
      return CustomScrollView(
        controller: scrollController,
        slivers: [
          ...header,
          const SliverProductGridSkeleton(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 16),
            extent: 316,
            button: true,
          ),
        ],
      );
    }
    if (_items.isEmpty && !_isSearchMode) {
      return CustomScrollView(
        controller: scrollController,
        slivers: [
          ...header,
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: HowItWorksSteps(
                title: 'How to add a review',
                steps: [
                  (
                    icon: Icons.search_rounded,
                    title: 'Find the product',
                    detail: 'Search for it above, or paste its Amazon or Flipkart link.',
                  ),
                  (
                    icon: Icons.touch_app_outlined,
                    title: 'Pick yours',
                    detail: 'Tap Add Review on your product in the results.',
                  ),
                  (
                    icon: Icons.star_rounded,
                    title: 'Rate it',
                    detail: 'Give it stars and a few honest words about how it was.',
                  ),
                  (
                    icon: Icons.groups_rounded,
                    title: 'Submit',
                    detail: 'Your review is shared with your friend circle.',
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return CustomScrollView(
        controller: scrollController,
        slivers: [
          ...header,
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _isSearchMode
                      ? 'No products found. Try a different search.'
                      : 'No products to show yet.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppTheme.secondaryText,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    Widget buildCard(ProductSuggestion item) => ProductSuggestionCard(
      heroTag: _photoHeroTag(item),
      photo: item.photo,
      title: item.title,
      seekingName: item.seekingName,
      seekingCount: item.seekingCount,
      onTap: () => _openItem(item, openAddReviewForm: false),
      onAddReview: () => _openItem(item, openAddReviewForm: true),
    );

    const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 220,
      crossAxisSpacing: 12,
      mainAxisSpacing: 12,
      mainAxisExtent: 316,
    );

    return CustomScrollView(
      controller: scrollController,
      slivers: [
        ...header,
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverGrid(
            gridDelegate: gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) => buildCard(_items[index]),
              childCount: _items.length,
            ),
          ),
        ),
        // Extra room at the end while the banner floats over the bottom,
        // so the last row can still scroll fully clear of it.
        SliverToBoxAdapter(
          child: SizedBox(height: _showCouldntFindBanner ? 88 : 12),
        ),
        if (_loadingMore)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: 24),
              child: Center(child: CircularProgressIndicator()),
            ),
          ),
      ],
    );
  }
}
