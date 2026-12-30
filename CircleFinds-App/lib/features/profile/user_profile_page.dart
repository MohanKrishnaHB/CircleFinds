import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/product_item.dart';
import '../../core/models/public_user.dart';
import '../../core/models/seek_item.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/block_dialog.dart';
import '../../shared/utils/report_dialog.dart';
import '../../shared/utils/toast.dart';
import '../../shared/widgets/action_sheet.dart';
import '../../shared/widgets/app_bottom_nav_bar.dart';
import '../../shared/widgets/compact_search_field.dart';
import '../../shared/widgets/product_card.dart';
import '../../shared/widgets/seeking_reviews_carousel.dart';
import '../../shared/widgets/sliding_tabs.dart';
import '../home/app_shell.dart';
import '../products/product_detail_page.dart';
import 'follow_list_page.dart';
import 'update_profile_page.dart';
import '../../shared/widgets/in_contacts_label.dart';
import '../../shared/widgets/state_swap.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/widgets/skeleton.dart';

class UserProfilePage extends StatefulWidget {
  const UserProfilePage({super.key, required this.userId, this.isTab = false, this.onOwnMenu});

  final int userId;

  /// Shown as the Profile tab itself (your own profile): no back button,
  /// and the shell already provides the bottom nav.
  final bool isTab;

  /// The ☰ button on your own profile (settings, logout, …); it's hidden on
  /// your own profile when null.
  final VoidCallback? onOwnMenu;

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  PublicUser? _profile;
  List<ProductItem> _products = [];
  List<SeekItem> _seeks = [];
  bool _loading = true;
  // Reviews come a page at a time, the next one fetched as the grid nears
  // the bottom (asks are few enough to come all at once).
  static const _pageSize = 20;
  int _productsPage = 0;
  bool _productsHaveMore = false;
  bool _loadingMore = false;
  // Bumped on every reload, so a page still in flight from before it is
  // dropped.
  int _generation = 0;
  // 0 = Products, 1 = Asks.
  int _selectedTab = 0;
  bool _followBusy = false;

  // Each tab's own search filters what's loaded, instantly as you type.
  // Reviews come a page at a time, so searching them also loads the rest
  // in the background — matches from later pages just join the grid.
  final _reviewsSearch = TextEditingController();
  final _asksSearch = TextEditingController();
  Future<void>? _moreProductsInFlight;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reviewsSearch.dispose();
    _asksSearch.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final session = context.read<SessionController>();
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadingMore = false;
    });
    final profile = await session.apiService.getUserProfile(session.token, widget.userId);
    List<ProductItem> products = [];
    List<SeekItem> seeks = [];
    if (profile != null && profile.contentVisibleToMe) {
      final productsFuture = session.apiService.fetchMyProducts(
        session.token,
        userId: widget.userId,
        pageSize: _pageSize,
      );
      final seeksFuture = session.apiService.getUserSeeks(session.token, widget.userId);
      products = await productsFuture;
      seeks = await seeksFuture;
    }
    if (!mounted || generation != _generation) return;
    setState(() {
      _profile = profile;
      _products = products;
      _productsPage = 0;
      _productsHaveMore = products.length >= _pageSize;
      _seeks = seeks;
      _loading = false;
    });
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.extentAfter < 600) _loadMoreProducts();
    return false;
  }

  /// The next page of reviews — or, if one's already on its way, that
  /// same request, so callers can wait on it either way.
  Future<void> _loadMoreProducts() {
    if (_loading || !_productsHaveMore || _selectedTab != 0) return Future.value();
    return _moreProductsInFlight ??=
        _fetchMoreProducts().whenComplete(() => _moreProductsInFlight = null);
  }

  Future<void> _fetchMoreProducts() async {
    final session = context.read<SessionController>();
    final generation = _generation;
    setState(() => _loadingMore = true);
    final items = await session.apiService.fetchMyProducts(
      session.token,
      userId: widget.userId,
      pageNumber: _productsPage + 1,
      pageSize: _pageSize,
    );
    if (!mounted || generation != _generation) return;
    setState(() {
      _productsPage++;
      _products = [..._products, ...items];
      _productsHaveMore = items.length >= _pageSize;
      _loadingMore = false;
    });
  }

  void _onReviewsSearchChanged(String _) {
    setState(() {});
    _loadAllProductsForSearch();
  }

  /// While there's a search, keeps loading pages until every review is in,
  /// so the filter covers all of them, not just the ones scrolled to.
  Future<void> _loadAllProductsForSearch() async {
    while (mounted &&
        _reviewsSearch.text.trim().isNotEmpty &&
        _productsHaveMore &&
        !_loading &&
        _selectedTab == 0) {
      final page = _productsPage;
      await _loadMoreProducts();
      // A failed or dropped page doesn't advance; don't spin on it.
      if (_productsPage == page) return;
    }
  }

  void _selectTab(int index) {
    setState(() => _selectedTab = index);
    // Picks up a reviews search left loading when the tab was switched.
    if (index == 0) _loadAllProductsForSearch();
  }

  bool _matches(String query, Iterable<String?> fields) =>
      fields.any((field) => field?.toLowerCase().contains(query) ?? false);

  List<ProductItem> get _visibleProducts {
    final query = _reviewsSearch.text.trim().toLowerCase();
    if (query.isEmpty) return _products;
    return _products
        .where((item) => _matches(query, [item.title, item.review, item.description]))
        .toList();
  }

  List<SeekItem> get _visibleSeeks {
    final query = _asksSearch.text.trim().toLowerCase();
    if (query.isEmpty) return _seeks;
    return _seeks
        .where((seek) => _matches(query, [seek.queryText, seek.matchedProductTitle]))
        .toList();
  }

  Widget _buildTabSearch({
    required TextEditingController controller,
    required String hint,
    required ValueChanged<String> onChanged,
    required VoidCallback onClear,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: CompactSearchField(
        controller: controller,
        hintText: hint,
        onChanged: onChanged,
        dismissKeyboardOnTapOutside: true,
        suffixIcon: controller.text.isEmpty
            ? Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(Icons.search, size: 22, color: AppTheme.secondaryText),
              )
            : CompactSearchField.compactIconButton(icon: Icons.clear, onPressed: onClear),
      ),
    );
  }

  Future<void> _toggleFollow() async {
    final profile = _profile;
    if (profile == null || _followBusy) return;
    final session = context.read<SessionController>();
    setState(() => _followBusy = true);

    if (profile.followStatus == null) {
      final status = await session.apiService.followUser(session.token, profile.id);
      if (mounted) {
        setState(() {
          if (status != null) {
            _profile = profile.copyWith(
              followStatus: status,
              followersCount: status == 'accepted' ? profile.followersCount + 1 : profile.followersCount,
            );
          }
          _followBusy = false;
        });
        if (status == 'accepted') _load();
      }
      return;
    }

    final isAccepted = profile.followStatus == 'accepted';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          isAccepted ? 'Unfollow @${profile.userName}?' : 'Cancel follow request?',
          style: TextStyle(
            color: Theme.of(dialogContext).colorScheme.onSurface,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(isAccepted ? 'Unfollow' : 'Cancel request'),
          ),
        ],
      ),
    );

    if (confirmed != true) {
      setState(() => _followBusy = false);
      return;
    }

    final success = await session.apiService.unfollowUser(session.token, profile.id);
    if (!mounted) return;
    setState(() {
      if (success) {
        _profile = profile.copyWith(
          followStatus: null,
          followersCount: isAccepted ? (profile.followersCount - 1).clamp(0, 1 << 30) : profile.followersCount,
        );
      }
      _followBusy = false;
    });
    if (success && isAccepted) _load();
  }

  Future<void> _blockUser(PublicUser profile) async {
    final navigator = Navigator.of(context);
    final blocked = await confirmAndBlockUser(
      context,
      userId: profile.id,
      userName: profile.userName,
    );
    if (blocked && mounted) navigator.pop();
  }

  /// The app bar's ⋮ menu, as a bottom action sheet. Unfollow only appears
  /// while there's a follow (or pending request) to undo; it reuses the
  /// follow button's confirm-then-unfollow flow.
  Future<void> _showOptionsSheet(PublicUser profile) async {
    final followStatus = profile.followStatus;
    final action = await showActionSheet<String>(
      context,
      items: [
        if (followStatus != null)
          ActionSheetItem(
            value: 'unfollow',
            icon: Icons.person_remove_outlined,
            label: followStatus == 'accepted' ? 'Unfollow User' : 'Cancel Follow Request',
          ),
        const ActionSheetItem(value: 'report', icon: Icons.flag_outlined, label: 'Report User'),
        const ActionSheetItem(value: 'block', icon: Icons.block, label: 'Block User', destructive: true),
      ],
    );

    if (!mounted || action == null) return;
    switch (action) {
      case 'unfollow':
        _toggleFollow();
      case 'report':
        showReportDialog(
          context,
          contentType: 'user',
          objectId: profile.id,
          title: 'Report @${profile.userName}',
        );
      case 'block':
        _blockUser(profile);
    }
  }

  Future<void> _editProfile() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const UpdateProfilePage(),
      ),
    );
    if (mounted) _load();
  }

  /// Same as Home's seek cards: tapping the card opens the asked-about
  /// product, "Add a review" opens it with the review form expanded — or,
  /// for a plain text ask with no product, the Add tab with the query.
  void _addReviewForSeek(SeekItem seek) {
    if (seek.matchedProductId != null) {
      _openSeekProduct(seek, openAddReviewForm: true);
      return;
    }
    Navigator.popUntil(context, (route) => route.isFirst);
    AppShell.shellKey.currentState?.openAddReview(initialQuery: seek.queryText);
  }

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

  Widget _buildProductsTab(PublicUser profile) {
    final query = _reviewsSearch.text.trim();
    // No box to search an empty tab with.
    if (_products.isEmpty && query.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: Text('No products shared yet.')),
      );
    }
    final products = _visibleProducts;
    return Column(
      children: [
        _buildTabSearch(
          controller: _reviewsSearch,
          hint: profile.isSelf ? 'Search your reviews' : 'Search their reviews',
          onChanged: _onReviewsSearchChanged,
          onClear: () => setState(_reviewsSearch.clear),
        ),
        if (products.isNotEmpty) _buildProductsGrid(profile, products),
        // Later pages are still coming in for the search.
        if (query.isNotEmpty && _loadingMore)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          )
        else if (products.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('No reviews match "$query".')),
          ),
      ],
    );
  }

  static const _reviewsGridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 220,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
    mainAxisExtent: 330,
  );

  Widget _buildProductsGrid(PublicUser profile, List<ProductItem> products) {
    // Two placeholder cards at the end while the next page loads — not
    // while searching, where a spinner below says more may still match.
    final placeholders = _loadingMore && _reviewsSearch.text.trim().isEmpty ? 2 : 0;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: products.length + placeholders,
      gridDelegate: _reviewsGridDelegate,
      itemBuilder: (context, index) {
        if (index >= products.length) return const Skeleton(child: ProductCardSkeleton());
        final item = products[index];
        final heroTag = 'profile/review-photo-${item.id}';
        return ProductCard(
          product: item,
          ownerName: profile.displayName,
          gridMode: true,
          heroTag: heroTag,
          onTap: () => Navigator.push(
            context,
            FadeThroughRoute(
              builder: (_) => ProductDetailPage(product: item, heroTag: heroTag),
            ),
          ),
        );
      },
    );
  }

  /// ⋮ on your own asks. An ask about a specific product can only be
  /// deleted — there's no wording of it to change.
  Future<void> _showSeekOptions(SeekItem seek) async {
    final action = await showActionSheet<String>(
      context,
      title: seek.matchedProductTitle ?? seek.queryText,
      items: [
        if (seek.matchedProductId == null)
          const ActionSheetItem(value: 'update', icon: Icons.edit_outlined, label: 'Update ask'),
        const ActionSheetItem(value: 'delete', icon: Icons.delete_outline, label: 'Delete ask', destructive: true),
      ],
    );
    if (!mounted) return;
    if (action == 'update') await _updateSeek(seek);
    if (action == 'delete') await _deleteSeek(seek);
  }

  Future<void> _updateSeek(SeekItem seek) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _EditAskDialog(seek: seek),
    );
    if (text == null || text == seek.queryText || !mounted) return;
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final updated = await session.apiService.updateSeek(session.token, seek.id, text);
    if (!mounted) return;
    if (updated == null) {
      final error = session.apiService.lastErrorMessage;
      messenger.showErrorToast(error.isNotEmpty ? error : 'Could not update. Try again.');
      return;
    }
    setState(() => _seeks = [for (final s in _seeks) s.id == seek.id ? updated : s]);
  }

  Future<void> _deleteSeek(SeekItem seek) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this ask?'),
        content: const Text("Your friends will no longer see that you're asking for a review on this."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.error),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await session.apiService.dismissSeek(session.token, seek.id);
    if (!mounted) return;
    if (!ok) {
      messenger.showErrorToast('Could not delete. Try again.');
      return;
    }
    setState(() => _seeks = _seeks.where((s) => s.id != seek.id).toList());
  }

  Widget _buildAsksTab(PublicUser profile) {
    if (_seeks.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: Text('No asks yet.')),
      );
    }
    final seeks = _visibleSeeks;
    return Column(
      children: [
        _buildTabSearch(
          controller: _asksSearch,
          hint: profile.isSelf ? 'Search your asks' : 'Search their asks',
          onChanged: (_) => setState(() {}),
          onClear: () => setState(_asksSearch.clear),
        ),
        if (seeks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 40),
            child: Center(child: Text('No asks match "${_asksSearch.text.trim()}".')),
          )
        else
          _buildAsksGrid(profile, seeks),
      ],
    );
  }

  Widget _buildAsksGrid(PublicUser profile, List<SeekItem> seeks) {
    return SeekingReviewsCarousel(
      seeks: seeks,
      gridLayout: true,
      showHeader: false,
      // Every ask here is this person's, so cards lead with the product.
      showAsker: false,
      // A little inset so the tab's clip doesn't shave the cards' shadows,
      // and room below the last row.
      gridPadding: const EdgeInsets.fromLTRB(2, 2, 2, 24),
      onAddReview: _addReviewForSeek,
      onCardTap: (seek) => _openSeekProduct(seek, openAddReviewForm: false),
      onMore: profile.isSelf ? _showSeekOptions : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    return Scaffold(
      appBar: AppBar(
        title: Text(profile?.displayName ?? 'Profile'),
        automaticallyImplyLeading: !widget.isTab,
        titleSpacing: widget.isTab ? AppTheme.rootTitleSpacing : null,
        actions: [
          if (profile != null && !profile.isSelf)
            IconButton(
              icon: const Icon(Icons.more_vert),
              tooltip: 'More options',
              onPressed: () => _showOptionsSheet(profile),
            )
          else if (widget.onOwnMenu != null)
            IconButton(
              icon: const Icon(Icons.menu),
              tooltip: 'Settings',
              onPressed: widget.onOwnMenu,
            ),
        ],
      ),
      bottomNavigationBar: widget.isTab ? null : const AppBottomNavBar(),
      body: _loading
          ? const ProfileSkeleton()
          : profile == null
              ? const Center(child: Text('User not found.'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 40,
                            backgroundImage: profile.profilePhoto.isNotEmpty
                                ? NetworkImage(profile.profilePhoto)
                                : null,
                            child: profile.profilePhoto.isEmpty
                                ? const Icon(Icons.person, size: 36)
                                : null,
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _StatColumn(label: 'Products', value: profile.productsCount),
                                _StatColumn(
                                  label: 'Followers',
                                  value: profile.followersCount,
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FollowListPage(
                                        userId: profile.id,
                                        title: 'Followers',
                                        mode: FollowListMode.followers,
                                      ),
                                    ),
                                  ),
                                ),
                                _StatColumn(
                                  label: 'Following',
                                  value: profile.followingCount,
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FollowListPage(
                                        userId: profile.id,
                                        title: 'Following',
                                        mode: FollowListMode.following,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile.displayName,
                                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                Text(
                                  '@${profile.userName}',
                                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
                                ),
                                if (profile.inContacts) ...[
                                  const SizedBox(height: 4),
                                  const InContactsLabel(),
                                ],
                                if (profile.isPrivate) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Icon(Icons.lock_outline, size: 14, color: AppTheme.secondaryText),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Private account',
                                        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (profile.isSelf) ...[
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 120,
                              height: 38,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                                onPressed: _editProfile,
                                child: const Text('Edit Profile'),
                              ),
                            ),
                          ] else ...[
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 120,
                              height: 38,
                              child: StateSwap(
                                stateKey: (profile.followStatus, profile.isPending),
                                child: profile.followStatus == null
                                    ? FilledButton(
                                        style: FilledButton.styleFrom(padding: EdgeInsets.zero),
                                        onPressed: _followBusy ? null : _toggleFollow,
                                        child: Text(profile.followsMe ? 'Follow Back' : 'Follow'),
                                      )
                                    : OutlinedButton(
                                        style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                                        onPressed: _followBusy ? null : _toggleFollow,
                                        child: Text(profile.isPending ? 'Requested' : 'Following'),
                                      ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 20),
                      if (!profile.contentVisibleToMe)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 40),
                          child: Column(
                            children: [
                              Icon(Icons.lock_outline, size: 40, color: AppTheme.secondaryText),
                              const SizedBox(height: 12),
                              const Text('This account is private.'),
                              const Text('Follow to see their finds.'),
                            ],
                          ),
                        )
                      else ...[
                        SlidingTabSelector(
                          labels: const ['Reviews', 'Asks'],
                          selected: _selectedTab,
                          onSelected: _selectTab,
                        ),
                        SlidingTabContent(
                          selected: _selectedTab,
                          onSelected: _selectTab,
                          // On the Profile tab, dragging right from Reviews
                          // still pulls in the previous bottom-nav tab.
                          onDragPastEdge: widget.isTab ? AppShell.shellKey.currentState?.dragTabs : null,
                          child: _selectedTab == 0 ? _buildProductsTab(profile) : _buildAsksTab(profile),
                        ),
                      ],
                    ],
                    ),
                  ),
                ),
    );
  }
}

class _StatColumn extends StatelessWidget {
  const _StatColumn({required this.label, required this.value, this.onTap});

  final String label;
  final int value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        child: Column(
          children: [
            Text(
              '$value',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(
              label,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rewording one of your asks. Its own widget so the text controller lives
/// exactly as long as the dialog.
class _EditAskDialog extends StatefulWidget {
  const _EditAskDialog({required this.seek});

  final SeekItem seek;

  @override
  State<_EditAskDialog> createState() => _EditAskDialogState();
}

class _EditAskDialogState extends State<_EditAskDialog> {
  late final _controller = TextEditingController(text: widget.seek.queryText);

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final text = _controller.text.trim();
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Update ask'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 255,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _save(),
        decoration: const InputDecoration(hintText: 'What do you want reviews for?'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _controller.text.trim().isEmpty ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
