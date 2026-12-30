import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/product_suggestion.dart';
import '../../../core/models/seek_item.dart';
import '../../../core/services/push_service.dart';
import '../../../core/state/session_controller.dart';
import '../../../shared/utils/suggestions_debouncer.dart';
import '../../../shared/widgets/app_bottom_nav_bar.dart';
import '../../../shared/widgets/compact_search_field.dart';
import '../../../shared/widgets/feature_help_card.dart';
import '../../../shared/widgets/onboarding_progress_bar.dart';
import '../../../core/config/app_config.dart';
import '../../../shared/widgets/product_search_prompt.dart';
import '../../../shared/widgets/spotlight_tip.dart';
import '../../../shared/widgets/seeking_reviews_carousel.dart';
import '../../../shared/widgets/suggestions_list.dart';
import '../../../shared/utils/url_text_split.dart';
import '../../home/app_shell.dart';
import '../product_detail_page.dart';
import 'add_review_entry_page.dart';
import 'ask_too.dart';
import 'askable_products.dart';
import 'seek_requests_page.dart';
import '../../../shared/utils/primary_scroll_listener.dart';
import '../../../shared/utils/onboarding_step_route.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/utils/toast.dart';
import '../../../core/config/screenshot_mode.dart';
import '../../../shared/widgets/skeleton.dart';

// The "?" explainer for asking — public so SearchPage's ask card can show
// the exact same popup.
const askReviewHelpIcon = Icons.reviews_rounded;
const askReviewHelpTitle = 'Ask your friend circle for a review';
const askReviewHelpDescription =
    'Not sure what to buy? Ask your friends for a review by clicking Ask. '
    "We'll let your followers know you're asking for a review on this product, "
    'so you have a better chance of getting one.';

/// Lets the viewer ask for a review on a product — browse the catalog or
/// search, tap "Ask" instead of "Add Review" (an immediate in-place toggle,
/// no form, no navigation), or ask for something by plain text when no
/// specific product applies. Reached from the "Ask for Your Product" button
/// on SeekRequestsPage (the reciprocal page, showing what *others* are
/// asking for), or — with [onboarding] true — as the final, mandatory "ask
/// for at least one product" onboarding step, after Add Review. Modeled on
/// AddReviewEntryPage's search/browse shell, but simplified: no manual-entry
/// fallback.
class SeekReviewPage extends StatefulWidget {
  const SeekReviewPage({super.key, this.onboarding = false});

  final bool onboarding;

  @override
  State<SeekReviewPage> createState() => _SeekReviewPageState();
}

class _SeekReviewPageState extends State<SeekReviewPage>
    with PrimaryScrollListener<SeekReviewPage>, AskableProducts<SeekReviewPage>, AskToo<SeekReviewPage> {
  static const _helpHeroTag = 'seek-review-help';
  static const _helpIcon = askReviewHelpIcon;
  static const _helpTitle = askReviewHelpTitle;
  static const _helpDescription = askReviewHelpDescription;

  final _query = TextEditingController();
  final _queryFocusNode = FocusNode();
  final _suggestionsDebouncer = SuggestionsDebouncer();

  bool _searching = false;
  final _searchBarKey = GlobalKey();
  bool _askingText = false;
  List<String> _suggestions = [];

  bool _isSearchMode = false;
  List<ProductSuggestion> _items = [];
  bool _loadingItems = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 0;
  int _amazonPage = 1;

  // What friends are asking about, under the empty state before any
  // search — one tap asks for the same thing yourself.
  static const _friendSeeksCount = 6;
  List<SeekItem> _friendSeeks = [];
  // While loading with none to show yet: a skeleton where they'll be.
  bool _friendSeeksLoading = false;

  /// Set once any ask succeeds this visit — combined with the user's
  /// existing asksCount (fetched before this page mounted) to decide
  /// whether the onboarding "Finish" button can be enabled. Never reset
  /// on an un-ask; showing intent once is enough for the mandatory gate.
  bool _hasAskedThisSession = false;

  bool get _showSuggestions =>
      _queryFocusNode.hasFocus &&
      _query.text.trim().isNotEmpty &&
      _suggestions.isNotEmpty;

  @override
  String get askHeroScope => 'ask-review';

  @override
  bool get askOnboarding => widget.onboarding;

  @override
  void onProductAsked() => setState(() => _hasAskedThisSession = true);

  @override
  bool get askTooOnboarding => widget.onboarding;

  @override
  void onAskedToo() => onProductAsked();

  @override
  void onTextSeekTap(SeekItem seek) => _searchFor(seek.queryText);

  // Guards against a genuine edge case: reaching this onboarding step while
  // asksCount is already >= 1 (e.g. the user asked for a review some other
  // way — the Search page's ask card, say — before landing here). There's
  // nothing left to do on this page in that case, so skip it entirely
  // rather than showing it anyway.
  bool _skippedBecauseAlreadyAsked = false;

  void _maybeSkipIfAlreadyAsked() {
    if (_skippedBecauseAlreadyAsked || !widget.onboarding || !mounted) return;
    final session = context.read<SessionController>();
    if ((session.user?.asksCount ?? 0) > 0) {
      _skippedBecauseAlreadyAsked = true;
      _finishOnboardingStep();
    }
  }

  @override
  void initState() {
    super.initState();
    // Checked synchronously off whatever's already cached (typically
    // correct by the time we get here — e.g. AddReviewEntryPage's own
    // onboarding "Add Later" already refreshed it) so the decision is made
    // before the first frame even renders, rather than letting this page's
    // own help-card popup flash on screen for a moment before redirecting
    // away — the popup belongs to actually being on this page, not to a
    // visit that's about to bounce straight back out of it.
    final session = context.read<SessionController>();
    final alreadySatisfied =
        widget.onboarding && (session.user?.asksCount ?? 0) > 0;
    if (alreadySatisfied) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _maybeSkipIfAlreadyAsked(),
      );
    }
    // Refreshes asksCount from the server — keeps onboarding completion state
    // accurate if the user already asked for a review and came back here
    // (e.g. via the back button from AppShell), rather than relying on a
    // stale snapshot from whenever the session first loaded.
    session.loadCurrentUser().then((_) => _maybeSkipIfAlreadyAsked());
    _query.addListener(_onQueryChanged);
    _queryFocusNode.addListener(_onFocusChanged);
    _loadBrowsePage(page: 0);
    _loadFriendSeeks();
    if (!alreadySatisfied) _showIntroTips(helpCard: widget.onboarding);
    if (ScreenshotMode.queryFor('ask_review') case final query?) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _searchFor(query));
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
        seenKey: AppConfig.askReviewSearchTipSeenKey,
        icon: Icons.search_rounded,
        title: 'Start with a search',
        description: 'Search the product you\'re thinking of, just like on Amazon or Flipkart. Pick it, then ask your friends.',
      );
    });
  }


  Future<void> _loadFriendSeeks() async {
    final session = context.read<SessionController>();
    if (session.isGuest) return;
    // Set before the first await, so a load from initState shows the
    // skeleton on the very first frame.
    _friendSeeksLoading = true;
    final page = await session.apiService.getFollowingSeeks(session.token, pageSize: _friendSeeksCount)
        // No connection: no asks, rather than a skeleton left up.
        .catchError((_) => (items: <SeekItem>[], hasMore: false));
    if (!mounted) return;
    setState(() {
      _friendSeeks = page.items;
      _friendSeeksLoading = false;
      noteAskingToo(page.items);
    });
  }

  /// The full list of friends' asks, with the same "I'm asking too"
  /// buttons; a plain text ask picked there comes back to be searched.
  Future<void> _openFriendsSeeking() async {
    final query = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) => SeekRequestsPage(onboarding: widget.onboarding, askMode: true),
      ),
    );
    if (!mounted) return;
    // Picks up anything asked over there.
    _loadFriendSeeks();
    if (query != null && query.isNotEmpty) _searchFor(query);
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
        final resolved = await session.apiService.resolveProductWithStatus(
          session.token,
          source: product.source,
          externalId: product.externalId,
          title: product.title,
          description: product.description,
          image: product.image,
          link: product.link,
        );
        if (!mounted) return;
        if (resolved == null) {
          messenger.showErrorToast('Could not load that product. Try again.');
          return;
        }
        // The product's own page, Ask Review first — and, if the link just
        // added it to the catalog, a way to fix its fetched details.
        Navigator.push(
          context,
          FadeThroughRoute(
            builder: (context) => ProductDetailPage(
              product: askableProductItem(resolved.id, product.title, product.image, product.link),
              onboarding: widget.onboarding,
              fromPastedLink: resolved.created,
              onAskedChanged: (asked) {
                if (asked && mounted) setState(() => _hasAskedThisSession = true);
              },
            ),
          ),
        );
        return;
      }
      if (split.remainingText.isEmpty) {
        setState(() => _searching = false);
        messenger.showErrorToast('Could not load that link. Try a different one.');
        return;
      }
      // Falls through below to search the leftover text instead.
    }
    final text = split.hasUrl ? split.remainingText : rawText;

    setState(() {
      _isSearchMode = true;
      _loadingItems = true;
      _items = [];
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
      messenger.showErrorToast('No products found. Try asking for it directly instead.');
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
      });
    } else {
      _loadBrowsePage(page: _page + 1);
    }
  }

  Future<void> _askForText() async {
    final text = _query.text.trim();
    if (text.isEmpty || _askingText) return;
    setState(() => _askingText = true);

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final seek = await session.apiService.createSeekRequest(
      session.token,
      text,
    );
    if (!mounted) return;
    setState(() => _askingText = false);

    if (seek == null) {
      messenger.showErrorToast('Could not save your request. Try again.');
      return;
    }
    messenger.showToast("Asked your friend circle about \"$text\"");
    await PushService.instance.offerAfterAsk(context);
    if (!mounted) return;
    _suggestionsDebouncer.cancel();
    _query.clear();
    setState(() {
      _suggestions = [];
      _isSearchMode = false;
      _hasAskedThisSession = true;
    });
    _loadBrowsePage(page: 0);
  }

  void _finishOnboardingStep() {
    // Final onboarding step — persists hasCompletedOnboarding so app.dart's
    // root gate never shows onboarding again on a future launch, then
    // clears the whole onboarding stack and drops straight into the app,
    // same as ProductDetailPage's onboarding finish after Add Review.
    context.read<SessionController>().markOnboardingComplete();
    ScaffoldMessenger.of(context).showToast("You're all set. Welcome to CircleFinds!");
    Navigator.of(context).pushAndRemoveUntil(
      OnboardingStepRoute(
        builder: (context) => AppShell(key: AppShell.shellKey),
      ),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.text.trim();
    final session = context.watch<SessionController>();
    final baselineAsked = (session.user?.asksCount ?? 0) > 0;
    final canContinue = baselineAsked || _hasAskedThisSession;
    // Now a real bottom-tab root (AppShell's own bar already shows there) as
    // well as something pushed standalone (e.g. the search ask card) —
    // only the latter needs this page's own stand-in bar; the tab-root
    // case would otherwise double up with AppShell's real one.
    // Asked of this page's own route: Navigator.canPop would also be true
    // for the tab root while a product page is pushed on top of it.
    final pushed = ModalRoute.of(context)?.isFirst == false;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.opaque,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('What do you want reviews for?'),
          titleSpacing: widget.onboarding ? null : AppTheme.rootTitleSpacing,
          actions: const [
            HelpIconButton(
              heroTag: _helpHeroTag,
              icon: _helpIcon,
              title: _helpTitle,
              description: _helpDescription,
            ),
          ],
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
                          builder: (context) =>
                              const AddReviewEntryPage(onboarding: true),
                        ),
                      );
                    }
                  },
                )
              : null,
          bottom: widget.onboarding
              ? const OnboardingProgressBar(step: 3, totalSteps: 3)
              : null,
        ),
        bottomNavigationBar: (!widget.onboarding && pushed)
            ? const AppBottomNavBar()
            : null,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(child: _buildGrid(_buildSearchSlivers(query))),
              if (widget.onboarding)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, AppTheme.bottomActionsInset),
                  child: Column(
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: canContinue ? _finishOnboardingStep : null,
                          child: const Text('Go to Home'),
                        ),
                      ),
                      TextButton(
                        onPressed: _finishOnboardingStep,
                        child: const Text('Ask Later'),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The search-first top of the page (the question is the app bar's
  /// title): what the search covers, the search bar
  /// (pinned while the products scroll), then asking for exactly what was
  /// typed, suggestions as you type, and quick example searches.
  List<Widget> _buildSearchSlivers(String query) {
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
              if (query.isNotEmpty) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _askingText ? null : _askForText,
                    child: _askingText
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(
                            'Ask for "$query"',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                ),
              ],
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
      if (!_isSearchMode && query.isEmpty)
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
            child: HowItWorksSteps(
              title: 'How to ask for reviews',
              steps: [
                (
                  icon: Icons.search_rounded,
                  title: 'Find the product',
                  detail: 'Search for it above, or paste its Amazon or Flipkart link.',
                ),
                (
                  icon: Icons.touch_app_outlined,
                  title: 'Tap Ask',
                  detail: "Tap Ask on the product you want reviews for. Can't find it? Ask with just its name.",
                ),
                (
                  icon: Icons.notifications_active_outlined,
                  title: 'Hear from friends',
                  detail: 'Your friend circle is asked, and their reviews come straight to you.',
                ),
              ],
            ),
          ),
          if (_friendSeeksLoading && _friendSeeks.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.only(top: 36, bottom: 16),
                child: SeekingReviewsSkeleton(grid: true, count: 4),
              ),
            ),
          if (_friendSeeks.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 36, bottom: 16),
                child: SeekingReviewsCarousel(
                  seeks: _friendSeeks,
                  gridLayout: true,
                  title: 'This is what your friends are asking about',
                  subtitle: 'Want reviews of these too? Ask your friends with one tap.',
                  onSeeAll: _openFriendsSeeking,
                  actionLabel: askTooLabel,
                  actionDone: isAskingToo,
                  onAddReview: askToo,
                  onCardTap: openAskTooSeek,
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
    return CustomScrollView(
      controller: scrollController,
      slivers: [
        ...header,
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverGrid(
            gridDelegate: AskableProducts.gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) => askableProductCard(_items[index]),
              childCount: _items.length,
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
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
