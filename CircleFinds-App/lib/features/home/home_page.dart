import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/config/screenshot_mode.dart';
import '../../core/models/community_product_summary.dart';
import '../../core/models/product_item.dart';
import '../../core/models/public_user.dart';
import '../../core/models/seek_item.dart';
import '../../core/services/contact_sync_service.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/brand_logo.dart';
import '../../shared/widgets/community_product_card.dart';
import '../../shared/widgets/locked_preview.dart';
import '../../shared/widgets/people_you_may_know_carousel.dart';
import '../../shared/widgets/seeking_reviews_carousel.dart';
import '../auth/login_sheet.dart';
import '../notifications/notifications_page.dart';
import '../profile/user_profile_page.dart';
import '../products/add_review/seek_requests_page.dart';
import '../products/product_detail_page.dart';
import '../search/search_page.dart';
import 'app_shell.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/utils/primary_scroll_listener.dart';
import '../../shared/widgets/skeleton.dart';

/// How many asks / people-you-may-know Home shows before "See all".
const _kHomePreviewCount = 5;
// Friends' asks are spread through the feed, one full-width row after
// every _kProductsBetweenSeeks products, until these run out.
const _kHomeSeekCount = 10;
const _kProductsBetweenSeeks = 4;

/// Roughly 3 grid rows of products between Home's mid-feed sections:
/// friends' asks come after the first 3 rows, "People you may know" (when
/// it isn't at the top) 3 rows after that.
const _kProductsPerFeedSection = 6;

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with PrimaryScrollListener<HomePage> {
  late Future<List<CommunityProductSummary>> _feedFuture;
  late Future<List<PublicUser>> _suggestionsFuture;
  late Future<int> _unreadNotificationCountFuture;
  List<SeekItem> _seeks = [];

  // The feed pages in as you scroll: first everything from your circle
  // (page 0 is _feedFuture, later pages land in _feedExtra), then, once
  // that's exhausted, the community's products until those run out too.
  // _generation bumps on every reload so a page from before a pull-to-
  // refresh can't land in the fresh list.
  static const _pageSize = 20;
  int _generation = 0;
  int _feedPage = 0;
  bool _feedHasMore = false;
  List<CommunityProductSummary> _feedExtra = [];
  int _communityPage = -1;
  bool _communityHasMore = true;
  List<CommunityProductSummary> _community = [];
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _loadAll();
    PushService.instance.foregroundPushes.addListener(_refreshUnreadCount);
    if (ScreenshotMode.enabled) return _openScreenshotPage();
    if (context.read<SessionController>().isGuest) return;
    // Notification permission is deliberately not asked here: it's offered
    // right after the user's first ask (PushService.offerAfterAsk).
    _maybeAutoRequestContacts();
  }

  @override
  void dispose() {
    PushService.instance.foregroundPushes.removeListener(_refreshUnreadCount);
    super.dispose();
  }

  // A push arrived while the app is open — the OS doesn't show it, so the
  // bell badge picks it up instead.
  void _refreshUnreadCount() {
    if (!mounted) return;
    setState(() {
      _unreadNotificationCountFuture = _loadUnreadNotificationCount(context.read<SessionController>());
    });
  }

  static bool _screenshotPageOpened = false;

  /// Screenshot mode: opens the page being captured on top of Home —
  /// `seek_requests`, `product` / `product:<n>` for the n-th feed item, or
  /// `friend_profile` for the profile of whoever reviewed the first one.
  void _openScreenshotPage() {
    if (_screenshotPageOpened) return;
    _screenshotPageOpened = true;
    final page = ScreenshotMode.page;
    if (page.startsWith('search:')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.push(context, FadeThroughRoute(builder: (_) => const SearchPage()));
      });
    } else if (page == 'seek_requests') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.push(context, MaterialPageRoute(builder: (_) => const SeekRequestsPage()));
      });
    } else if (page == 'friend_profile') {
      _feedFuture.then((items) {
        final userId = items.map((item) => item.reviewerId).nonNulls.firstOrNull;
        if (mounted && userId != null) _openProfile(userId);
      });
    } else if (page.startsWith('product')) {
      final index = int.tryParse(page.split(':').last) ?? 0;
      _feedFuture.then((items) {
        if (!mounted || index >= items.length) return;
        final item = items[index];
        Navigator.push(
          context,
          FadeThroughRoute(builder: (_) => ProductDetailPage(product: _toProductItem(item))),
        );
      });
    }
  }

  // Most existing users land here without ever going through onboarding's
  // follow-suggestions step, so this is the other place we actively ask for
  // contacts access on arrival — not just wait for a "Sync" tap. But firing
  // the OS prompt on the very first visit is too eager, so it's gated
  // behind backend-configurable thresholds (Django admin, no deploy): only
  // once the app has been opened at least N times and the user still
  // follows fewer than M people. Below that (or once permission has already
  // been decided), the existing tap-only "Sync" rows elsewhere are the only
  // way to trigger it.
  void _maybeAutoRequestContacts() {
    const service = ContactSyncService();
    service.status().then((status) async {
      if (!mounted ||
          status.isGranted ||
          status.isPermanentlyDenied ||
          status.isRestricted) {
        return;
      }
      final session = context.read<SessionController>();
      final config = await session.getRemoteConfig();
      final prefs = await SharedPreferences.getInstance();
      final visitCount = prefs.getInt(AppConfig.appOpenCountKey) ?? 0;
      final followingCount = session.user?.followingCount ?? 0;
      if (!mounted) return;
      final shouldPrompt =
          visitCount >= config.minAppOpensBeforeContactsPrompt &&
          followingCount < config.minFollowingBeforeContactsPrompt;
      if (!shouldPrompt) return;
      final matches = await service.requestAndSync(context, session);
      if (mounted && matches != null) _onContactsSynced(matches);
    });
  }

  void _loadAll() {
    final session = context.read<SessionController>();
    _generation++;
    _feedPage = 0;
    _feedHasMore = false;
    _feedExtra = [];
    _communityPage = -1;
    _communityHasMore = true;
    _community = [];
    _loadingMore = false;
    _feedFuture = _loadFeed(session);
    _suggestionsFuture = _loadSuggestions(session);
    _unreadNotificationCountFuture = _loadUnreadNotificationCount(session);
    _seeks = [];
    _loadSeeks(session);
  }

  Future<List<CommunityProductSummary>> _loadFeed(SessionController session) async {
    final generation = _generation;
    if (session.isGuest) {
      // No circle to show — the public feed is the whole grid. Page 0
      // lands here; later pages come through _loadMore's community path.
      final result = await session.apiService.getPublicFeed(pageSize: _pageSize);
      if (mounted && generation == _generation) {
        _communityPage = 0;
        _communityHasMore = result.hasMore;
      }
      return result.items;
    }
    if (session.token.isEmpty) return [];
    final items = await session.apiService.fetchFeed(session.token, pageSize: _pageSize);
    if (mounted && generation == _generation) {
      _feedHasMore = items.length >= _pageSize;
      // A short (or empty — following nobody) circle feed goes straight on
      // to the community's products rather than waiting for a scroll.
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
    }
    return items;
  }

  /// Loads the next page once the user is near the bottom — also re-checked
  /// after each page, so a page too short to scroll keeps filling the screen.
  @override
  void onPrimaryScroll() => _maybeLoadMore();

  void _maybeLoadMore() {
    if (!mounted || !hasSinglePrimaryScroll) return;
    if (scrollController.position.extentAfter < 600) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loadingMore || (!_feedHasMore && !_communityHasMore)) return;
    final session = context.read<SessionController>();
    if (session.token.isEmpty && !session.isGuest) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    if (_feedHasMore) {
      final items = await session.apiService.fetchFeed(
        session.token,
        pageNumber: _feedPage + 1,
        pageSize: _pageSize,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _feedPage++;
        _feedExtra = [..._feedExtra, ...items];
        _feedHasMore = items.length >= _pageSize;
        _loadingMore = false;
      });
    } else {
      final result = session.isGuest
          ? await session.apiService.getPublicFeed(
              pageNumber: _communityPage + 1,
              pageSize: _pageSize,
            )
          : await session.apiService.getCommunityFeed(
              session.token,
              pageNumber: _communityPage + 1,
              pageSize: _pageSize,
            );
      if (!mounted || generation != _generation) return;
      setState(() {
        _communityPage++;
        _community = [..._community, ...result.items];
        _communityHasMore = result.hasMore;
        _loadingMore = false;
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeLoadMore());
  }

  // One more than shown, so the carousel knows to end with "See all".
  Future<List<PublicUser>> _loadSuggestions(SessionController session) {
    if (session.isGuest) return Future.value([]);
    return session.apiService.getSuggestedUsers(session.token, limit: _kHomePreviewCount + 1);
  }

  Future<void> _loadSeeks(SessionController session) async {
    if (session.isGuest) return;
    final generation = _generation;
    final page = await session.apiService.getFollowingSeeks(session.token, pageSize: _kHomeSeekCount);
    if (mounted && generation == _generation) setState(() => _seeks = page.items);
  }

  void _addReviewForSeek(SeekItem seek) {
    if (seek.matchedProductId != null) {
      _openSeekProduct(seek, openAddReviewForm: true);
      return;
    }
    AppShell.shellKey.currentState?.openAddReview(initialQuery: seek.queryText);
  }

  /// A plain text ask (no product linked) becomes a search for it on Add
  /// Review, as its button does.
  void _onSeekCardTap(SeekItem seek) {
    if (seek.matchedProductId == null) {
      _addReviewForSeek(seek);
      return;
    }
    _openSeekProduct(seek, openAddReviewForm: false);
  }

  /// Tapping the card body just opens the matched product's page; tapping
  /// "Add a review" opens it with the review form already expanded — same
  /// distinction as seek_requests_page.dart.
  void _openSeekProduct(SeekItem seek, {required bool openAddReviewForm}) {
    final productId = seek.matchedProductId;
    if (productId == null) return;
    Navigator.push(
      context,
      FadeThroughRoute(
        builder: (context) => ProductDetailPage(
          product: ProductItem(
            id: '$productId',
            productId: '$productId',
            title: seek.matchedProductTitle ?? seek.queryText,
            link: seek.matchedProductLink ?? '',
            photo: seek.matchedProductPhoto ?? '',
            rating: 0,
            review: '',
            ownerId: 0,
            ownerUserName: '',
            profileLink: '',
          ),
          openAddReviewForm: openAddReviewForm,
        ),
      ),
    );
  }

  void _onContactsSynced(List<PublicUser> matches) {
    final session = context.read<SessionController>();
    setState(() {
      _suggestionsFuture = _loadSuggestions(session);
    });
  }

  Future<int> _loadUnreadNotificationCount(SessionController session) async {
    if (session.isGuest) return 0;
    return session.apiService.getUnreadNotificationCount(session.token);
  }

  void _openProfile(int userId) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => UserProfilePage(userId: userId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();

    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppTheme.rootTitleSpacing,
        title: const Row(
          children: [
            BrandMark(height: 30),
            SizedBox(width: 10),
            Text('CircleFinds'),
          ],
        ),
        actions: [
          if (session.isGuest)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  minimumSize: const Size(0, 34),
                ),
                onPressed: () => showLoginSheet(context, title: 'Log in to CircleFinds'),
                child: const Text('Log in'),
              ),
            )
          else
          FutureBuilder<int>(
            future: _unreadNotificationCountFuture,
            builder: (context, snapshot) {
              final count = snapshot.data ?? 0;
              return IconButton(
                icon: Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  child: const Icon(Icons.notifications_outlined),
                ),
                tooltip: 'Notifications',
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const NotificationsPage()),
                  );
                  if (mounted) setState(_loadAll);
                },
              );
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async => setState(_loadAll),
        child: FutureBuilder<List<CommunityProductSummary>>(
          future: _feedFuture,
          builder: (context, feedSnapshot) {
            if (feedSnapshot.connectionState == ConnectionState.waiting) {
              return Skeleton(
                child: CustomScrollView(
                  controller: scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [_searchBarSliver(), const SliverProductGridSkeleton()],
                ),
              );
            }
            if (feedSnapshot.hasError) {
              return ListView(
                children: const [
                  SizedBox(height: 120),
                  Center(child: Text('Unable to load feed.')),
                ],
              );
            }

            // Pages fetched by offset can overlap if a new review moves a
            // product up between requests — keep only its first card.
            final seen = <String>{};
            final items = [...?feedSnapshot.data, ..._feedExtra]
                .where((item) => seen.add(item.productId))
                .toList();
            if (session.isGuest) {
              return CustomScrollView(
                controller: scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  _searchBarSliver(),
                  _guestTeaserSliver(),
                  _guestSectionHeaderSliver(),
                  if (items.isNotEmpty) _productsGridSliver(items, heroPrefix: _reviewHeroPrefix),
                  if (_communityItems(seen) case final community when community.isNotEmpty)
                    _productsGridSliver(community, heroPrefix: _communityHeroPrefix, top: 0),
                  if (_loadingMore) _loadingMoreSliver(),
                  if (!_loadingMore && !_communityHasMore && items.isNotEmpty)
                    _guestFeedEndSliver(),
                ],
              );
            }

            // Below the backend-set number of follows, "People you may
            // know" surfaces at the very top of the feed (new users benefit
            // most from it); at/above it, it moves down past a few rows of
            // products instead.
            final followingCount = session.user?.followingCount ?? 0;
            final showSuggestionsAtTop = followingCount <
                session.remoteConfig.minFollowingForHomeSuggestionsBelowFeed;

            const n = _kProductsPerFeedSection;
            final firstItems = items.take(n).toList();
            final secondItems = showSuggestionsAtTop
                ? const <CommunityProductSummary>[]
                : items.skip(n).take(n).toList();
            final restItems = items.skip(showSuggestionsAtTop ? n : 2 * n).toList();

            // Friends' asks, one after every few products down the feed —
            // each taken once, in order, so they stay put as pages load.
            var seekIndex = 0;
            List<Widget> withSeeks(
              List<CommunityProductSummary> items, {
              required String heroPrefix,
              double top = 16,
            }) {
              final slivers = <Widget>[];
              var rest = items;
              while (rest.isNotEmpty && seekIndex < _seeks.length) {
                slivers
                  ..add(_productsGridSliver(
                    rest.take(_kProductsBetweenSeeks).toList(),
                    heroPrefix: heroPrefix,
                    top: slivers.isEmpty ? top : 0,
                  ))
                  ..add(_seekRowSliver(_seeks[seekIndex++]));
                rest = rest.skip(_kProductsBetweenSeeks).toList();
              }
              if (rest.isNotEmpty) {
                slivers.add(_productsGridSliver(
                  rest,
                  heroPrefix: heroPrefix,
                  top: slivers.isEmpty ? top : 0,
                ));
              }
              return slivers;
            }

            return CustomScrollView(
              controller: scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                _searchBarSliver(),
                if (showSuggestionsAtTop) _suggestionsSliver(),
                ...withSeeks(firstItems, heroPrefix: _reviewHeroPrefix),
                ...withSeeks(secondItems, heroPrefix: _reviewHeroPrefix),
                if (!showSuggestionsAtTop) _suggestionsSliver(),
                ...withSeeks(restItems, heroPrefix: _reviewHeroPrefix),
                ...withSeeks(_communityItems(seen), heroPrefix: _communityHeroPrefix, top: 0),
                if (_loadingMore) _loadingMoreSliver(),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _loadingMoreSliver() {
    return const SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.only(bottom: 24),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      ),
    );
  }

  // Guest Home: what logging in adds, above the public product grid.
  Widget _guestTeaserSliver() {
    final textTheme = Theme.of(context).textTheme;
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Material(
          borderRadius: BorderRadius.circular(16),
          color: AppTheme.alternate,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => showLoginSheet(context, title: 'Log in to see your friends\' finds'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Icon(Icons.diversity_3_rounded, color: AppTheme.secondary, size: 28),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'See what your friends recommend',
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Log in to see reviews from people you know and follow friends.',
                          style: textTheme.bodySmall?.copyWith(color: AppTheme.secondary),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppTheme.secondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _guestSectionHeaderSliver() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Text(
          'Popular on CircleFinds',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: AppTheme.primaryText,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  // The public feed stops after a few pages; the rest needs an account.
  Widget _guestFeedEndSliver() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        child: LoginPromptCard(
          title: 'Want to see more?',
          message: 'Log in to keep browsing and see reviews from your friends.',
          buttonLabel: 'Log in to see more',
          onPressed: () => showLoginSheet(context, title: 'Log in to see more'),
        ),
      ),
    );
  }

  // No section header — this reads as a continuous extension of the
  // product grid above (following-content first, community filling up the
  // rest), not a distinct callout. Skips anything already in the circle
  // feed ([seen]).
  List<CommunityProductSummary> _communityItems(Set<String> seen) =>
      _community.where((item) => seen.add(item.productId)).toList();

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

  // Tap-only — looks like a search field but just opens the real one
  // (SearchPage), which auto-focuses its own field on arrival. Not a real
  // TextField itself so there's nothing ambiguous about where typing
  // actually happens.
  Widget _searchBarSliver() {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        // Flies up into SearchPage's search field (see searchBarHeroTag).
        child: Hero(
          tag: searchBarHeroTag,
          child: Material(
            color: AppTheme.fill,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => Navigator.push(
                context,
                FadeThroughRoute(builder: (_) => const SearchPage()),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    Icon(Icons.search, color: AppTheme.secondaryText, size: 22),
                    const SizedBox(width: 8),
                    // Flexible + ellipsis: mid-flight the pill narrows to the
                    // search field's width.
                    Flexible(
                      child: Text(
                        context.read<SessionController>().isGuest
                            ? 'Search products'
                            : 'Search products or friends',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.secondaryText,
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _seekRowSliver(SeekItem seek) => SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        sliver: SliverToBoxAdapter(
          child: SeekRow(
            seek: seek,
            onAction: () => _addReviewForSeek(seek),
            onTap: () => _onSeekCardTap(seek),
          ),
        ),
      );

  Widget _suggestionsSliver() {
    return SliverToBoxAdapter(
      child: FutureBuilder<List<PublicUser>>(
        future: _suggestionsFuture,
        builder: (context, snapshot) {
          // Always build the carousel, even with no suggestions yet — it
          // decides for itself whether to show (it may still have a "sync
          // contacts" card to offer even when there's nothing else here).
          final users = snapshot.data ?? [];
          return PeopleYouMayKnowCarousel(
            users: users,
            maxVisible: _kHomePreviewCount,
            onUserTap: (user) => _openProfile(user.id),
            onContactsSynced: _onContactsSynced,
            onSeeAll: () => Navigator.push(
              context,
              FadeThroughRoute(
                builder: (_) => const SearchPage(initialTab: SearchTab.people),
              ),
            ),
          );
        },
      ),
    );
  }

  static const _reviewHeroPrefix = 'home/review-photo';
  static const _communityHeroPrefix = 'home/community-photo';

  Widget _productsGridSliver(
    List<CommunityProductSummary> items, {
    required String heroPrefix,
    double top = 16,
  }) {
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, top, 16, 16),
      sliver: SliverGrid(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          mainAxisExtent: CommunityProductCard.gridExtent,
        ),
        delegate: SliverChildBuilderDelegate((context, index) {
          final item = items[index];
          final heroTag = '$heroPrefix-${item.productId}';
          return CommunityProductCard(
            item: item,
            heroTag: heroTag,
            onTap: () => Navigator.push(
              context,
              FadeThroughRoute(
                builder: (_) => ProductDetailPage(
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
}
