import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/models/product_item.dart';
import '../../../core/models/seek_item.dart';
import '../../../core/state/session_controller.dart';
import '../../../shared/widgets/app_bottom_nav_bar.dart';
import '../../../shared/widgets/feature_help_card.dart';
import '../../../shared/widgets/seeking_reviews_carousel.dart';
import '../product_detail_page.dart';
import 'ask_too.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/widgets/skeleton.dart';

/// Full list of what people you follow are searching for and haven't found
/// yet — same data and card style as the home feed's carousel, reached from
/// the Add Review page. Picking "Add a review" here hands the query text
/// back to the caller instead of navigating further.
///
/// With [askMode] (reached from Ask Review's "See All"), each card offers
/// "I'm asking too" instead — asking your own friends for the same thing.
class SeekRequestsPage extends StatefulWidget {
  const SeekRequestsPage({super.key, this.onboarding = false, this.askMode = false});

  /// True only when reached transitively during onboarding (via Add
  /// Review's "Know what your friends are looking for" link while
  /// `AddReviewEntryPage.onboarding` is true) — hides the bottom nav bar,
  /// since no AppShell is mounted yet to hand its taps off to.
  final bool onboarding;

  final bool askMode;

  @override
  State<SeekRequestsPage> createState() => _SeekRequestsPageState();
}

class _SeekRequestsPageState extends State<SeekRequestsPage> with AskToo<SeekRequestsPage> {
  static const _helpHeroTag = 'seek-requests-help';
  static const _helpIcon = Icons.volunteer_activism_rounded;
  static const _helpTitle = 'Requests from your friends';
  static const _helpDescription =
      "These are products people in your friend circle are hoping someone has an honest opinion on. "
      "If you've used one, add a quick review — it goes straight to them.";

  static const _pageSize = 20;

  // Paged in as the list scrolls near its end.
  final List<SeekItem> _seeks = [];
  int _nextPage = 0;
  bool _hasMore = true;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    final session = context.read<SessionController>();
    if (session.token.isEmpty) {
      setState(() => _hasMore = false);
      return;
    }
    setState(() => _loading = true);
    final page = await session.apiService.getFollowingSeeks(
      session.token,
      pageNumber: _nextPage,
      pageSize: _pageSize,
    );
    if (!mounted) return;
    setState(() {
      _seeks.addAll(page.items);
      noteAskingToo(page.items);
      _nextPage++;
      _hasMore = page.hasMore;
      _loading = false;
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 400) _loadMore();
    return false;
  }

  /// Tapping the card body just opens the matched product's page (no form);
  /// tapping "Add a review" opens it with the review form already expanded.
  /// Neither is possible when the seek has no matched product — that case
  /// falls back to handing the plain text query back to the caller.
  void _openProduct(SeekItem seek, {required bool openAddReviewForm}) {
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

  void _onAddReview(SeekItem seek) {
    if (seek.matchedProductId != null) {
      _openProduct(seek, openAddReviewForm: true);
      return;
    }
    Navigator.pop(context, seek.queryText);
  }

  // A plain text ask goes back to Add Review to be searched, as its
  // button does.
  void _onCardTap(SeekItem seek) {
    if (seek.matchedProductId == null) {
      _onAddReview(seek);
      return;
    }
    _openProduct(seek, openAddReviewForm: false);
  }

  @override
  bool get askTooOnboarding => widget.onboarding;

  // A plain text ask goes back to Ask Review to be searched.
  @override
  void onTextSeekTap(SeekItem seek) => Navigator.pop(context, seek.queryText);

  Widget _buildList() {
    if (_seeks.isEmpty) {
      if (_loading || _hasMore) return const SeekGridSkeleton();
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'No one you follow is asking for a review right now.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppTheme.secondaryText,
                ),
          ),
        ),
      );
    }
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: SingleChildScrollView(
        child: Column(
          children: [
            SeekingReviewsCarousel(
              seeks: _seeks,
              // Ask Review's own grid of "I'm asking too" cards; otherwise
              // the full-width rows Home and Add Review show.
              gridLayout: widget.askMode,
              listLayout: !widget.askMode,
              showHeader: false,
              actionLabel: widget.askMode ? askTooLabel : null,
              actionDone: widget.askMode ? isAskingToo : null,
              onAddReview: widget.askMode ? askToo : _onAddReview,
              onCardTap: widget.askMode ? openAskTooSeek : _onCardTap,
            ),
            if (_hasMore)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ask Requests'),
        actions: const [
          HelpIconButton(
            heroTag: _helpHeroTag,
            icon: _helpIcon,
            title: _helpTitle,
            description: _helpDescription,
          ),
        ],
      ),
      bottomNavigationBar: widget.onboarding ? null : const AppBottomNavBar(),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.askMode
                      ? 'Your friends want reviews of these products. Want them too? Ask your friends with one tap.'
                      : 'Some of your friends are looking to get a review of these products. '
                          'Help your friends!',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: AppTheme.secondaryText,
                      ),
                ),
              ],
            ),
          ),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }
}
