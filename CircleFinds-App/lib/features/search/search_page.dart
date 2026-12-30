import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/community_product_summary.dart';
import '../../core/models/product_item.dart';
import '../../core/models/product_suggestion.dart';
import '../../core/models/public_user.dart';
import '../../core/models/search_results_bundle.dart';
import '../../core/services/contact_sync_service.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/suggestions_debouncer.dart';
import '../../shared/utils/url_text_split.dart';
import '../../shared/widgets/app_bottom_nav_bar.dart';
import '../../shared/widgets/community_product_card.dart';
import '../../shared/widgets/compact_search_field.dart';
import '../../shared/widgets/feature_help_card.dart';
import '../../shared/widgets/suggestions_list.dart';
import '../home/app_shell.dart';
import '../profile/user_profile_page.dart';
import '../products/add_review/askable_products.dart';
import '../products/add_review/seek_review_page.dart';
import '../products/product_detail_page.dart';
import '../../shared/utils/primary_scroll_listener.dart';
import '../../shared/utils/require_login.dart';
import '../../shared/widgets/in_contacts_label.dart';
import '../../shared/widgets/state_swap.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/utils/toast.dart';
import '../../core/config/screenshot_mode.dart';
import '../../shared/widgets/skeleton.dart';

/// The Products / Profiles filter pills. No filter (null) shows both: a
/// short Profiles section above the product results. Home's "People you may
/// know" → "See All" opens straight into [people].
enum SearchTab { products, people }

/// Shared by Home's search pill and this page's search field, so the pill
/// flies up into the field when Search opens (and back on pop).
const searchBarHeroTag = 'search-bar';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.initialTab});

  final SearchTab? initialTab;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage>
    with PrimaryScrollListener<SearchPage>, AskableProducts<SearchPage> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  // The query the current results belong to — results only change on an
  // explicit search, not while typing, so this can lag behind the field.
  String _submittedQuery = '';
  final _suggestionsDebouncer = SuggestionsDebouncer();
  List<String> _suggestions = [];
  Future<SearchResultsBundle>? _productFuture;
  Future<List<CommunityProductSummary>>? _feedFuture;
  bool _askedForReview = false;
  bool _askInFlight = false;
  bool _resolvingLink = false;

  // Below the CircleFinds results (or in their place, when nothing
  // matches), the same search on Amazon and Flipkart, so the product can
  // be picked and asked about right here — as on the Ask Review page.
  // Null until it comes back.
  List<ProductSuggestion>? _storeItems;
  bool _storeLoading = false;
  bool _storeLoadingMore = false;
  bool _storeHasMore = false;
  int _storePage = 1;

  late SearchTab? _filter = widget.initialTab;

  // Empty query still fetches — the full Profiles view shows everyone
  // (browsable, paginated), not just typed-search results. Null until the
  // first fetch, so switching to Profiles knows whether it still needs one.
  String? _peopleQuery;
  List<PublicUser> _peopleResults = [];
  bool _peopleLoading = false;
  int _peoplePage = 0;
  bool _peopleHasMore = false;
  bool _peopleLoadingMore = false;
  final Set<int> _followBusyIds = {};
  // Profiles search runs as you type, a beat after the last keystroke.
  Timer? _peopleDebounce;

  bool get _peopleMode => _filter == SearchTab.people;

  bool get _showSuggestions =>
      _focusNode.hasFocus &&
      _controller.text.trim().isNotEmpty &&
      _suggestions.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onQueryChanged);
    _focusNode.addListener(_onFocusChanged);
    final session = context.read<SessionController>();
    if (session.isGuest) {
      // Guests: products only — no feed of their own, no people search.
      _filter = _filter == SearchTab.people ? null : _filter;
      _feedFuture = session.apiService.getPublicFeed().then(
        (result) => result.items,
      );
      return;
    }
    _feedFuture = session.token.isEmpty
        ? Future.value([])
        : session.apiService.fetchFeed(session.token);
    if (ScreenshotMode.queryFor('search') case final query?) {
      _controller.text = query;
      WidgetsBinding.instance.addPostFrameCallback((_) => _search());
    }
    // Landing directly in the Profiles filter (e.g. Home's "People you may
    // know" → "See All") still needs the initial browse fetch — nothing
    // else triggers it when the query starts empty.
    if (_peopleMode) _loadPeople('', page: 0);
  }

  @override
  void dispose() {
    _controller.removeListener(_onQueryChanged);
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _suggestionsDebouncer.cancel();
    _peopleDebounce?.cancel();
    super.dispose();
  }

  // Drives the clear ("x") button's visibility and the autocomplete
  // suggestions. Typing never runs a product search by itself (see
  // _onFocusChanged and _submitSearch for what does), but the Profiles view
  // searches live, on every change.
  void _onQueryChanged() {
    setState(() {});
    final query = _controller.text.trim();
    if (_peopleMode) {
      _peopleDebounce?.cancel();
      _peopleDebounce = Timer(const Duration(milliseconds: 250), () {
        if (mounted && _peopleMode && query != _peopleQuery) {
          _loadPeople(query, page: 0, live: true);
        }
      });
    } else {
      _updateSuggestions();
    }
    if (query.isEmpty) {
      setState(() {
        _submittedQuery = '';
        _productFuture = null;
      });
      _syncPeopleToQuery();
    }
  }

  // Same autocomplete as SeekReviewPage/AddReviewEntryPage, shown only while
  // the field is focused.
  void _updateSuggestions() {
    if (!_focusNode.hasFocus) {
      if (_suggestions.isNotEmpty) setState(() => _suggestions = []);
      return;
    }
    final session = context.read<SessionController>();
    // Autocomplete is a logged-in endpoint.
    if (session.isGuest) return;
    _suggestionsDebouncer.onTextChanged(
      _controller.text,
      fetch: (query) =>
          session.apiService.getProductSuggestions(session.token, query),
      onResult: (suggestions) {
        if (!mounted) return;
        setState(() => _suggestions = suggestions);
      },
    );
  }

  // Leaving the field (keyboard submit, tapping elsewhere on the page) is
  // what actually runs the search — the same "dismissing the keyboard is
  // intent to search" rule SeekReviewPage uses.
  void _onFocusChanged() {
    if (_focusNode.hasFocus) return;
    _suggestionsDebouncer.cancel();
    if (_suggestions.isNotEmpty) setState(() => _suggestions = []);
    _search();
  }

  /// An explicit search (keyboard submit, paste, or a picked suggestion).
  /// While the field is focused, unfocusing is enough — _onFocusChanged
  /// then runs the search, so it never fires twice.
  void _submitSearch() {
    _suggestionsDebouncer.cancel();
    setState(() => _suggestions = []);
    if (_focusNode.hasFocus) {
      _focusNode.unfocus();
    } else {
      _search();
    }
  }

  void _selectSuggestion(String suggestion) {
    _controller.text = suggestion;
    _submitSearch();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _controller.text = text;
    _submitSearch();
  }

  void _clearSearch() {
    _suggestionsDebouncer.cancel();
    setState(() {
      _controller.clear();
      _submittedQuery = '';
      _suggestions = [];
      _productFuture = null;
      _askedForReview = false;
      _askInFlight = false;
    });
    _syncPeopleToQuery();
  }

  @override
  void onPrimaryScroll() {
    if (!hasSinglePrimaryScroll) return;
    final position = scrollController.position;
    if (position.pixels < position.maxScrollExtent - 300) return;
    if (_peopleMode) {
      _loadMorePeople();
    } else {
      _loadMoreStoreItems();
    }
  }

  @override
  String get askHeroScope => 'search-ask';

  @override
  bool get promptAskIfNoReviews => true;

  /// Tries to resolve [url] to a real product and, if found, navigates
  /// straight to it — returns whether that succeeded, so callers can fall
  /// back to a plain-text search of whatever's left over when it didn't.
  Future<bool> _searchByUrl(String url) async {
    final session = context.read<SessionController>();
    setState(() => _resolvingLink = true);
    final result = await session.apiService.searchProductByUrl(
      session.token,
      url,
    );
    if (!mounted) return false;
    setState(() => _resolvingLink = false);
    if (!result.isDetailed) return false;
    final product = result.detailedProduct!;
    final productId = await session.apiService.resolveProduct(
      session.token,
      source: product.source,
      externalId: product.externalId,
      title: product.title,
      description: product.description,
      image: product.image,
      link: product.link,
    );
    if (!mounted) return false;
    if (productId == null) return false;
    Navigator.push(
      context,
      FadeThroughRoute(
        builder: (_) => ProductDetailPage(
          promptAskIfNoReviews: true,
          product: ProductItem(
            id: '$productId',
            productId: '$productId',
            title: product.title,
            link: product.link,
            photo: product.image,
            rating: 0,
            review: '',
            ownerId: 0,
            ownerUserName: '',
            profileLink: '',
          ),
        ),
      ),
    );
    return true;
  }

  Future<void> _search() async {
    if (_resolvingLink) return;
    final rawQuery = _controller.text.trim();
    // Refocusing and leaving without editing shouldn't refetch the same query.
    if (rawQuery.isEmpty || rawQuery == _submittedQuery) return;
    setState(() {
      _submittedQuery = rawQuery;
      _askedForReview = false;
      _askInFlight = false;
    });
    // Both run on every search, so switching pills afterwards is instant.
    if (!context.read<SessionController>().isGuest) {
      unawaited(_loadPeople(rawQuery, page: 0));
    }
    unawaited(_runProductSearch(rawQuery));
  }

  // With the query cleared, the Profiles view browses everyone, while the
  // combined view goes back to the feed preview and needs no fetch.
  // The Profiles view follows whatever's in the field, searched or not.
  void _syncPeopleToQuery() {
    final query = _controller.text.trim();
    if (_peopleMode && _peopleQuery != query) {
      _loadPeople(query, page: 0);
    }
  }

  void _toggleFilter(SearchTab tab) {
    if (tab == SearchTab.people && context.read<SessionController>().isGuest) {
      requireLogin(
        context,
        title: 'Log in to find your friends',
        then: () {
          setState(() => _filter = SearchTab.people);
          _loadPeople(_submittedQuery, page: 0);
        },
      );
      return;
    }
    setState(() => _filter = _filter == tab ? null : tab);
    _syncPeopleToQuery();
  }

  Future<void> _runProductSearch(String rawQuery) async {
    final session = context.read<SessionController>();
    // A pasted "check this out https://amazon.com/x" names the link, not
    // the leftover words, as the actual product — try that first and only
    // fall back to a plain-text search of what's left if it doesn't
    // resolve to anything.
    final split = UrlTextSplit.from(rawQuery);
    final isGuest = session.isGuest;
    if (split.hasUrl && isGuest && split.remainingText.isEmpty) {
      // Looking a link up needs an account; any words around it can still
      // be searched below.
      _submittedQuery = '';
      requireLogin(
        context,
        title: 'Log in to look up a product link',
        then: _retrySearch,
      );
      return;
    }
    if (split.hasUrl && !isGuest) {
      final resolved = await _searchByUrl(split.url!);
      if (resolved) return;
      if (!mounted) return;
      if (split.remainingText.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showErrorToast('Could not load that link. Try a different one.');
        return;
      }
    }
    final query = split.hasUrl ? split.remainingText : rawQuery;
    final future = isGuest
        ? session.apiService.searchPublicProducts(query)
        : session.apiService.searchProducts(session.token, query);
    setState(() {
      _productFuture = future;
      _storeItems = null;
      _storeLoading = false;
      _storeLoadingMore = false;
    });
    final SearchResultsBundle? bundle;
    try {
      bundle = await future;
    } catch (_) {
      // The FutureBuilder shows the failure.
      return;
    }
    if (!mounted || !identical(future, _productFuture)) return;
    setState(() => _storeLoading = !isGuest && query.isNotEmpty);
    if (!_storeLoading) return;
    // CircleFinds' results show straight away; the store results fill in
    // below them.
    final items = await session.apiService.searchAmazonProducts(
      session.token,
      bundle.query.isNotEmpty ? bundle.query : query,
    );
    if (!mounted || !identical(future, _productFuture)) return;
    setState(() {
      _storeLoading = false;
      _storeItems = items
          .map(ProductSuggestion.fromAmazonSearchResult)
          .toList();
      _storePage = 1;
      _storeHasMore = items.isNotEmpty;
    });
  }

  Future<void> _loadMoreStoreItems() async {
    final items = _storeItems;
    if (items == null || _storeLoadingMore || !_storeHasMore) return;
    final future = _productFuture;
    final session = context.read<SessionController>();
    setState(() => _storeLoadingMore = true);
    final query = (await future)?.query ?? _submittedQuery;
    if (!mounted || !identical(future, _productFuture)) return;
    final more = await session.apiService.searchAmazonProducts(
      session.token,
      query,
      page: _storePage + 1,
    );
    if (!mounted || !identical(future, _productFuture)) return;
    setState(() {
      _storePage++;
      _storeItems = [
        ...items,
        ...more.map(ProductSuggestion.fromAmazonSearchResult),
      ];
      _storeHasMore = more.isNotEmpty;
      _storeLoadingMore = false;
    });
  }

  // Pushes anyone already followed/requested to the bottom — the backend
  // already orders contact matches first within that, so a stable partition
  // (not a re-sort) keeps that ordering intact inside each group. Re-run
  // over the whole accumulated list on every page so the split holds up
  // across pagination, not just within a single page of results.
  List<PublicUser> _sortPeopleResults(List<PublicUser> results) {
    final notConnected = <PublicUser>[];
    final connected = <PublicUser>[];
    for (final user in results) {
      (user.followStatus == null ? notConnected : connected).add(user);
    }
    return [...notConnected, ...connected];
  }

  /// [live] (searching as you type) keeps the current results on screen
  /// until the new ones arrive, instead of flashing a spinner per keystroke.
  Future<void> _loadPeople(
    String query, {
    required int page,
    bool live = false,
  }) async {
    final session = context.read<SessionController>();
    setState(() {
      _peopleQuery = query;
      if (page == 0 && !live) {
        _peopleLoading = true;
        _peopleResults = [];
        _peopleHasMore = false;
      } else {
        _peopleLoadingMore = true;
      }
    });
    final results = await session.apiService.searchUsers(
      session.token,
      query,
      pageNumber: page,
    );
    if (!mounted || query != _peopleQuery) return;
    setState(() {
      _peopleLoading = false;
      _peopleLoadingMore = false;
      _peoplePage = page;
      _peopleResults = _sortPeopleResults(
        page == 0 ? results : [..._peopleResults, ...results],
      );
      _peopleHasMore = results.isNotEmpty;
    });
  }

  Future<void> _loadMorePeople() async {
    if (_peopleLoading || _peopleLoadingMore || !_peopleHasMore) return;
    await _loadPeople(_peopleQuery ?? '', page: _peoplePage + 1);
  }

  /// Re-runs the current query, e.g. after logging in from this page so
  /// the results (and the ask card) become the full logged-in version.
  void _retrySearch() {
    setState(() => _submittedQuery = '');
    _search();
  }

  Future<void> _askForReview(int seekId) async {
    if (_askInFlight || _askedForReview) return;
    final session = context.read<SessionController>();
    setState(() => _askInFlight = true);
    final success = await session.apiService.askForReview(
      session.token,
      seekId,
    );
    if (!mounted) return;
    setState(() {
      _askInFlight = false;
      if (success) _askedForReview = true;
    });
    if (success) await PushService.instance.offerAfterAsk(context);
  }

  @override
  Widget build(BuildContext context) {
    // SearchPage is both a bottom-tab root (inside AppShell — no route to
    // pop, leading button means "switch to Home tab") and a standalone
    // pushed page (e.g. Home's new quick-search bar, or "People you may
    // know" → "See All") — here there IS a route to pop, and the bottom nav
    // bar needs to be added back in since AppShell's own isn't part of this
    // pushed route.
    // Asked of this page's own route: Navigator.canPop would also be true
    // for the tab root while a product page is pushed on top of it.
    final pushed = ModalRoute.of(context)?.isFirst == false;
    final session = context.watch<SessionController>();

    return Scaffold(
      bottomNavigationBar: pushed ? const AppBottomNavBar() : null,
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 16),
            child: Column(
              children: [
                // No separate AppBar — the search field itself is the page's
                // only header, auto-focused on arrival, with the usual
                // leading button immediately to its left.
                Row(
                  children: [
                    IconButton(
                      icon: const BackButtonIcon(),
                      onPressed: () {
                        if (pushed) {
                          Navigator.pop(context);
                        } else {
                          AppShell.shellKey.currentState?.goToTab(0);
                        }
                      },
                    ),
                    Expanded(
                      child: Hero(
                        tag: searchBarHeroTag,
                        // Mid-flight, draw Home's static pill (both ways)
                        // rather than a second live copy of this TextField.
                        flightShuttleBuilder:
                            (_, _, direction, fromContext, toContext) =>
                                ((direction == HeroFlightDirection.push
                                                ? fromContext
                                                : toContext)
                                            .widget
                                        as Hero)
                                    .child,
                        child: CompactSearchField(
                          controller: _controller,
                          focusNode: _focusNode,
                          autofocus: true,
                          hintText: switch (_filter) {
                            SearchTab.people => 'Search profiles',
                            SearchTab.products => 'Search products',
                            null => 'Search products or friends',
                          },
                          // Same icon + text position as Home's search
                          // pill: 14 inset, 22 icon, text at 44 (incl. the
                          // field's built-in 4 gap after a prefix icon).
                          prefixIcon: Padding(
                            padding: EdgeInsets.only(left: 14, right: 4),
                            child: Icon(
                              Icons.search,
                              color: AppTheme.secondaryText,
                              size: 22,
                            ),
                          ),
                          onSubmitted: (_) => _submitSearch(),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_controller.text.isNotEmpty)
                                CompactSearchField.compactIconButton(
                                  icon: Icons.clear,
                                  onPressed: _clearSearch,
                                ),
                              _resolvingLink
                                  ? const Padding(
                                      padding: EdgeInsets.all(8),
                                      child: SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      ),
                                    )
                                  : CompactSearchField.compactIconButton(
                                      icon: Icons.content_paste,
                                      tooltip: 'Paste',
                                      onPressed: _pasteFromClipboard,
                                    ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                AnimatedSuggestionsList(
                  visible: _showSuggestions,
                  suggestions: _suggestions,
                  onTap: _selectSuggestion,
                  padding: const EdgeInsets.fromLTRB(8, 8, 0, 0),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 0, 0),
                  child: Row(
                    children: [
                      _FilterPill(
                        label: 'Products',
                        selected: _filter == SearchTab.products,
                        onTap: () => _toggleFilter(SearchTab.products),
                      ),
                      const SizedBox(width: 8),
                      _FilterPill(
                        label: 'Profiles',
                        selected: _filter == SearchTab.people,
                        onTap: () => _toggleFilter(SearchTab.people),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8, top: 8),
                    child: _fadeSwitch(
                      _peopleMode
                          ? 'people'
                          : (_filter, _productFuture ?? 'feed'),
                      _peopleMode
                          ? _buildPeopleResults()
                          : _buildProductResults(session),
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

  // Cross-fades the results area between its states (feed preview →
  // loading → results / no-reviews card) instead of hard-swapping. [key]
  // must change exactly when the state does — e.g. each new search's
  // future — so rebuilds within one state (like the ask card flipping to
  // "Asked") don't re-fade.
  Widget _fadeSwitch(Object key, Widget child) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.passthrough, children: [...previous, ?current]),
      child: KeyedSubtree(key: ValueKey(key), child: child),
    );
  }

  // Same as Home: friends' reviews, then the community's, as one continuous
  // grid (no Amazon results), below the Profiles section when unfiltered.
  // The ask card sits after the first two rows (at the usual
  // 2-column width) so it's seen without burying the reviews, or stands
  // alone when there are none.
  static const _resultsBeforeAskCard = 4;

  Widget _buildProductResults(SessionController session) {
    if (_productFuture == null) return _buildFeedPreview(session);
    return FutureBuilder<SearchResultsBundle>(
      future: _productFuture,
      builder: (context, snapshot) => _fadeSwitch(
        snapshot.connectionState,
        _productResultsBody(session, snapshot),
      ),
    );
  }

  Widget _productResultsBody(
    SessionController session,
    AsyncSnapshot<SearchResultsBundle> snapshot,
  ) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Skeleton(
        child: CustomScrollView(slivers: [SliverProductGridSkeleton()]),
      );
    }
    final bundle = snapshot.data;
    if (bundle == null) {
      return const Center(child: Text('Unable to load search results.'));
    }

    final following = bundle.following;
    final public = bundle.public;
    // Guest results carry no seek — the card is still offered, behind login.
    final askCard = bundle.seekId == null && !session.isGuest
        ? null
        : SliverToBoxAdapter(
            child: _AskForReviewCard(
              query: bundle.query.isNotEmpty ? bundle.query : _submittedQuery,
              hasReviews: following.isNotEmpty || public.isNotEmpty,
              productsBelow:
                  _storeLoading || (_storeItems?.isNotEmpty ?? false),
              asked: _askedForReview,
              busy: _askInFlight,
              onAsk: session.isGuest
                  ? () => requireLogin(
                      context,
                      title: 'Log in to ask your friend circle',
                      then: _retrySearch,
                    )
                  : () => _askForReview(bundle.seekId!),
            ),
          );

    final profiles = _profilesSectionSlivers();
    if (following.isEmpty && public.isEmpty) {
      if (askCard == null) {
        const message = Text('No matching reviews found.');
        if (profiles.isEmpty) return const Center(child: message);
        return CustomScrollView(
          slivers: [
            ...profiles,
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: message),
              ),
            ),
          ],
        );
      }
      return CustomScrollView(
        slivers: [
          ...profiles,
          askCard,
          ..._storeItemsSlivers(foundLocally: false),
        ],
      );
    }

    final topFollowing = following.take(_resultsBeforeAskCard).toList();
    final topPublic = public
        .take(_resultsBeforeAskCard - topFollowing.length)
        .toList();
    final restFollowing = following.skip(topFollowing.length).toList();
    final restPublic = public.skip(topPublic.length).toList();
    return CustomScrollView(
      slivers: [
        ...profiles,
        if (profiles.isNotEmpty) _sectionHeaderSliver('Products'),
        if (topFollowing.isNotEmpty) _productGridSliver(session, topFollowing),
        if (topPublic.isNotEmpty) _communityGridSliver(topPublic),
        ?askCard,
        if (restFollowing.isNotEmpty)
          _productGridSliver(session, restFollowing),
        if (restPublic.isNotEmpty) _communityGridSliver(restPublic),
        ..._storeItemsSlivers(foundLocally: true),
      ],
    );
  }

  /// The store results, under CircleFinds' own (or under the "didn't find
  /// it" card when there are none): pick the product, then ask for reviews
  /// of it.
  List<Widget> _storeItemsSlivers({required bool foundLocally}) {
    final items = _storeItems;
    final header = _sectionHeaderSliver(
      foundLocally
          ? 'Not the one? Ask your friends about these'
          : 'Find your product',
    );
    if (_storeLoading) {
      return [
        header,
        const Skeleton(
          child: SliverProductGridSkeleton(
            count: 4,
            padding: EdgeInsets.zero,
            extent: 316,
            button: true,
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 20)),
      ];
    }
    if (items == null || items.isEmpty) return const [];
    return [
      header,
      SliverGrid(
        gridDelegate: AskableProducts.gridDelegate,
        delegate: SliverChildBuilderDelegate(
          (context, index) => askableProductCard(items[index]),
          childCount: items.length,
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: 20)),
      if (_storeLoadingMore)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.only(bottom: 24),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
    ];
  }

  // The combined (no filter) view's top few matching profiles, with "See
  // all" switching to the Profiles pill. Empty when filtered to Products or
  // nobody matches.
  static const _profilesPreviewCount = 3;

  List<Widget> _profilesSectionSlivers() {
    if (_filter != null ||
        _peopleLoading ||
        _peopleQuery != _submittedQuery ||
        _peopleResults.isEmpty) {
      return const [];
    }
    final preview = _peopleResults.take(_profilesPreviewCount).toList();
    return [
      SliverToBoxAdapter(
        child: Row(
          children: [
            Expanded(
              child: Text(
                'Profiles',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppTheme.primaryText,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (_peopleResults.length > preview.length || _peopleHasMore)
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => _toggleFilter(SearchTab.people),
                child: const Text('See all'),
              ),
          ],
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 16),
        sliver: SliverList.separated(
          itemCount: preview.length,
          itemBuilder: (context, index) => _buildPersonRow(preview[index]),
          separatorBuilder: (context, index) => const Divider(height: 1),
        ),
      ),
    ];
  }

  // Shown before any search is submitted, so Search isn't a dead empty page.
  Widget _buildFeedPreview(SessionController session) {
    return FutureBuilder<List<CommunityProductSummary>>(
      future: _feedFuture,
      builder: (context, snapshot) {
        final Widget body;
        final items = snapshot.data ?? [];
        if (snapshot.connectionState == ConnectionState.waiting) {
          body = const Skeleton(
            child: CustomScrollView(slivers: [SliverProductGridSkeleton()]),
          );
        } else if (items.isEmpty) {
          body = const Center(
            child: Text('Search for products you recommend.'),
          );
        } else {
          body = CustomScrollView(
            slivers: [
              _sectionHeaderSliver(
                session.isGuest ? 'Popular on CircleFinds' : 'From your feed',
              ),
              // Own Hero scope: this and the results grid briefly overlap
              // while cross-fading and can show the same review.
              _productGridSliver(session, items, heroScope: 'search-feed'),
            ],
          );
        }
        return _fadeSwitch(snapshot.connectionState, body);
      },
    );
  }

  Widget _sectionHeaderSliver(String title) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: AppTheme.primaryText,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Widget _productGridSliver(
    SessionController session,
    List<CommunityProductSummary> items, {
    String heroScope = 'search',
  }) {
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 20),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: CommunityProductCard.gridExtent,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          final heroTag = '$heroScope/review-photo-${item.productId}';
          return CommunityProductCard(
            item: item,
            heroTag: heroTag,
            onTap: () => Navigator.push(
              context,
              FadeThroughRoute(
                builder: (_) => ProductDetailPage(
                  promptAskIfNoReviews: true,
                  product: _toProductItem(item),
                  heroTag: heroTag,
                ),
              ),
            ),
          );
        }, childCount: items.length),
      ),
    );
  }

  ProductItem _toProductItem(CommunityProductSummary item) => ProductItem(
    id: item.productId,
    productId: item.productId,
    title: item.title,
    link: item.link,
    photo: item.photo,
    rating: 0,
    review: '',
    ownerId: 0,
    ownerUserName: '',
    profileLink: '',
  );

  Widget _communityGridSliver(List<CommunityProductSummary> items) {
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 20),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: CommunityProductCard.gridExtent,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          final heroTag = 'search/community-photo-${item.productId}';
          return CommunityProductCard(
            item: item,
            heroTag: heroTag,
            onTap: () => Navigator.push(
              context,
              FadeThroughRoute(
                builder: (_) => ProductDetailPage(
                  promptAskIfNoReviews: true,
                  product: _toProductItem(item),
                  heroTag: heroTag,
                ),
              ),
            ),
          );
        }, childCount: items.length),
      ),
    );
  }

  void _onPeopleContactsSynced(List<PublicUser> matches) {
    // The backend already sorts contact matches first, so the simplest way
    // to reflect that in what's on screen is just re-fetching page 0 of the
    // current query fresh, rather than trying to splice `matches` in by hand.
    _loadPeople(_peopleQuery ?? '', page: 0);
  }

  Future<void> _followUser(int resultIndex, PublicUser user) async {
    final session = context.read<SessionController>();
    setState(() => _followBusyIds.add(user.id));
    final status = await session.apiService.followUser(session.token, user.id);
    if (!mounted) return;
    setState(() {
      _followBusyIds.remove(user.id);
      if (status != null) {
        _peopleResults[resultIndex] = user.copyWith(followStatus: status);
      }
    });
  }

  Widget _buildPersonRow(PublicUser user) {
    final resultIndex = _peopleResults.indexWhere((u) => u.id == user.id);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundImage: user.profilePhoto.isNotEmpty
            ? NetworkImage(user.profilePhoto)
            : null,
        child: user.profilePhoto.isEmpty ? const Icon(Icons.person) : null,
      ),
      title: Text(user.displayName),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '@${user.userName}',
            style: TextStyle(color: AppTheme.secondaryText),
          ),
          if (user.inContacts) ...[
            const SizedBox(height: 2),
            const InContactsLabel(),
          ],
        ],
      ),
      trailing: user.isSelf
          ? null
          : SizedBox(
              width: 96,
              height: 32,
              child: StateSwap(
                stateKey: (
                  user.isFollowing,
                  user.isPending,
                  _followBusyIds.contains(user.id),
                ),
                child: (user.isFollowing || user.isPending)
                    ? OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        onPressed: null,
                        child: Text(user.isPending ? 'Requested' : 'Following'),
                      )
                    : FilledButton(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          textStyle: const TextStyle(fontSize: 12),
                        ),
                        onPressed:
                            (_followBusyIds.contains(user.id) ||
                                resultIndex == -1)
                            ? null
                            : () => _followUser(resultIndex, user),
                        child: _followBusyIds.contains(user.id)
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(user.followsMe ? 'Follow Back' : 'Follow'),
                      ),
              ),
            ),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => UserProfilePage(userId: user.id)),
      ),
    );
  }

  Widget _buildPeopleResults() {
    if (_peopleLoading) {
      return const PersonListSkeleton();
    }

    final showEmptyMessage = _peopleResults.isEmpty;
    final itemCount =
        1 +
        _peopleResults.length +
        (_peopleLoadingMore ? 1 : 0) +
        (showEmptyMessage ? 1 : 0);
    return ListView.separated(
      controller: scrollController,
      itemCount: itemCount,
      separatorBuilder: (context, index) =>
          index == 0 ? const SizedBox.shrink() : const Divider(height: 1),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _PeopleSyncRow(onSynced: _onPeopleContactsSynced),
          );
        }
        final resultIndex = index - 1;
        if (resultIndex < _peopleResults.length) {
          return _buildPersonRow(_peopleResults[resultIndex]);
        }
        if (showEmptyMessage && resultIndex == _peopleResults.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(child: Text('No matching people found.')),
          );
        }
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      },
    );
  }
}

/// One of the Products / Profiles filter pills under the search field.
/// Unselected it looks like a secondary (outlined) button, selected a filled
/// one. Plain GestureDetector — no ripple — with the change animating.
class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          border: Border.all(color: AppTheme.primary, width: 1.5),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: selected ? Colors.white : scheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _AskForReviewCard extends StatelessWidget {
  const _AskForReviewCard({
    required this.query,
    required this.hasReviews,
    this.productsBelow = false,
    required this.asked,
    required this.busy,
    required this.onAsk,
  });

  final String query;

  /// Whether the search found any reviews at all — switches the card from
  /// the "nobody's reviewed this" empty state to the "want more?" nudge
  /// shown between result rows.
  final bool hasReviews;

  /// Whether store results for the product follow the card, to pick from.
  final bool productsBelow;
  final bool asked;
  final bool busy;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x141F1A10),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  hasReviews
                      ? 'Want more reviews?'
                      : 'Didn\'t find "$query" on CircleFinds',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText,
                  ),
                ),
              ),
              const HelpIconButton(
                heroTag: 'search-ask-review-help',
                icon: askReviewHelpIcon,
                title: askReviewHelpTitle,
                description: askReviewHelpDescription,
                size: 18,
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            hasReviews
                ? "Ask your friends for their review — they'll see it's you asking."
                : productsBelow
                ? 'None of your friends have reviewed it yet. Find your product below and ask them for a review — or ask for it as you typed it.'
                : "None of your friends have reviewed it yet. Ask them for a review — they'll see it's you asking, so you're more likely to get one.",
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: AppTheme.secondaryText,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: StateSwap(
              stateKey: (asked, busy),
              child: asked
                  ? Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      decoration: BoxDecoration(
                        color: AppTheme.alternate,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.check,
                            color: AppTheme.tertiary,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Asked — your friends were notified',
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: AppTheme.tertiary,
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ],
                      ),
                    )
                  : FilledButton(
                      onPressed: busy ? null : onAsk,
                      child: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              'Ask for "$query" review',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// First item in the People list — same row layout as onboarding's sync row
/// (not a boxed card), hiding itself once contacts access is already
/// granted or a sync just completed.
class _PeopleSyncRow extends StatefulWidget {
  const _PeopleSyncRow({required this.onSynced});

  final ValueChanged<List<PublicUser>> onSynced;

  @override
  State<_PeopleSyncRow> createState() => _PeopleSyncRowState();
}

class _PeopleSyncRowState extends State<_PeopleSyncRow> {
  static const _service = ContactSyncService();
  bool _hidden = false;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    _service.status().then((status) {
      if (mounted && status.isGranted) setState(() => _hidden = true);
    });
  }

  Future<void> _sync() async {
    final session = context.read<SessionController>();
    setState(() => _syncing = true);
    final matches = await _service.requestAndSync(context, session);
    if (!mounted) return;
    setState(() => _syncing = false);
    if (matches != null) {
      setState(() => _hidden = true);
      widget.onSynced(matches);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();

    return Row(
      children: [
        CircleAvatar(
          radius: 22,
          backgroundColor: AppTheme.secondaryBackground,
          child: Icon(Icons.contacts_outlined, color: AppTheme.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Find which of your friends use this app',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: AppTheme.primaryText,
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 96,
          height: 32,
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: EdgeInsets.zero,
              textStyle: const TextStyle(fontSize: 12),
            ),
            onPressed: _syncing ? null : _sync,
            child: _syncing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Find'),
          ),
        ),
      ],
    );
  }
}
