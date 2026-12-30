import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/notification_item.dart';
import '../../core/models/public_user.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/follow_requests_banner.dart';
import '../products/add_review/seek_requests_page.dart';
import '../products/product_detail_page.dart';
import '../profile/follow_requests_page.dart';
import '../profile/user_profile_page.dart';
import 'notification_settings_page.dart';
import 'push_navigation.dart';
import '../../shared/utils/primary_scroll_listener.dart';
import '../../shared/utils/fade_through.dart';
import '../../shared/widgets/skeleton.dart';

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage>
    with PrimaryScrollListener<NotificationsPage> {
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  late final Future<List<FollowRequest>> _followRequestsFuture;
  final List<NotificationItem> _items = [];

  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    final session = context.read<SessionController>();
    _followRequestsFuture = session.apiService.getFollowRequests(session.token);
    _load(page: 0);
    // Clears the Home bell badge — best-effort, doesn't block the list.
    session.apiService.markNotificationsRead(session.token);
  }

  @override
  void onPrimaryScroll() {
    if (!hasSinglePrimaryScroll) return;
    final position = scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 300) _loadMore();
  }

  Future<void> _load({required int page}) async {
    final session = context.read<SessionController>();
    if (page == 0) setState(() => _loading = true);
    final result = await session.apiService.getNotifications(session.token, pageNumber: page);
    if (!mounted) return;
    setState(() {
      _page = page;
      if (page == 0) {
        _items
          ..clear()
          ..addAll(result.items);
      } else {
        _items.addAll(result.items);
      }
      _hasMore = result.hasMore;
      _loading = false;
      _loadingMore = false;
    });
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    setState(() => _loadingMore = true);
    await _load(page: _page + 1);
  }

  VoidCallback? _onTapFor(NotificationItem item) {
    switch (item.type) {
      case NotificationType.followRequest:
        return () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const FollowRequestsPage()),
            );
      case NotificationType.followAccepted:
      case NotificationType.newFollower:
        return () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => UserProfilePage(userId: item.actorId)),
            );
      case NotificationType.askPosted when item.productId == null:
        return () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SeekRequestsPage()),
            );
      default:
        final productId = item.productId;
        if (productId == null) return null;
        return () => Navigator.push(
              context,
              FadeThroughRoute(
                builder: (_) => ProductDetailPage(
                  product: productStub(
                    id: productId,
                    title: item.productTitle ?? '',
                    photo: item.productPhoto ?? '',
                  ),
                ),
              ),
            );
    }
  }

  /// The words after the actor's name, and the bold product label (if any).
  (String, String?) _textFor(NotificationItem item) {
    final productLabel =
        item.productTitle?.isNotEmpty == true ? item.productTitle! : item.queryText ?? 'a product';
    switch (item.type) {
      case NotificationType.reviewAdded:
        return ('added a review for', productLabel);
      case NotificationType.askAnswered:
        return ('reviewed something you asked about:', productLabel);
      case NotificationType.reviewLiked:
        return ('liked your review of', productLabel);
      case NotificationType.followRequest:
        return ('wants to follow you', null);
      case NotificationType.followAccepted:
        return ('accepted your follow request', null);
      case NotificationType.newFollower:
        return ('started following you', null);
      case NotificationType.askPosted:
      case NotificationType.unknown:
        return ('asked for a review on', productLabel);
    }
  }

  // "Last 7 days" / "Last 30 days" / full-month-name buckets for anything
  // older — items arrive newest-first and pagination never interleaves
  // older items ahead of newer ones, so a single forward pass is enough.
  List<Widget> _buildSections() {
    if (_items.isEmpty) {
      return [
        Padding(
          padding: EdgeInsets.all(32),
          child: Center(
            child: Text(
              'No notifications yet.',
              style: TextStyle(color: AppTheme.secondaryText),
            ),
          ),
        ),
      ];
    }

    final now = DateTime.now();
    final order = <String>[];
    final buckets = <String, List<NotificationItem>>{};
    for (final item in _items) {
      final date = DateTime.tryParse(item.createdAt) ?? now;
      final age = now.difference(date).inDays;
      final label = age <= 7
          ? 'Last 7 days'
          : age <= 30
              ? 'Last 30 days'
              : '${_months[date.month - 1]} ${date.year}';
      (buckets[label] ??= []).add(item);
      if (!order.contains(label)) order.add(label);
    }

    final widgets = <Widget>[];
    for (final label in order) {
      widgets.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Text(
            label,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: AppTheme.primaryText,
                  fontWeight: FontWeight.w700,
                ),
          ),
        ),
      );
      widgets.addAll(buckets[label]!.map(_buildRow));
    }
    return widgets;
  }

  Widget _buildRow(NotificationItem item) {
    final hasProductPhoto = (item.productPhoto ?? '').isNotEmpty;
    final (actionText, productLabel) = _textFor(item);

    return ListTile(
      onTap: _onTapFor(item),
      leading: CircleAvatar(
        backgroundImage: item.actorProfilePhoto.isNotEmpty ? NetworkImage(item.actorProfilePhoto) : null,
        child: item.actorProfilePhoto.isEmpty ? const Icon(Icons.person) : null,
      ),
      title: Text.rich(
        TextSpan(
          style: Theme.of(context).textTheme.bodyMedium,
          children: [
            TextSpan(
              text: item.actorName.isNotEmpty ? item.actorName : item.actorUserName,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            TextSpan(text: ' $actionText${productLabel != null ? ' ' : ''}'),
            if (productLabel != null)
              TextSpan(
                text: productLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
          ],
        ),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: hasProductPhoto
          ? ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(
                item.productPhoto!,
                width: 44,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const SizedBox(width: 44, height: 44),
              ),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Notification settings',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const NotificationSettingsPage()),
            ),
          ),
        ],
      ),
      body: _loading
          ? const PersonListSkeleton(trailing: false)
          : ListView(
              controller: scrollController,
              children: [
                FutureBuilder<List<FollowRequest>>(
                  future: _followRequestsFuture,
                  builder: (context, snapshot) {
                    final count = snapshot.data?.length ?? 0;
                    if (count == 0) return const SizedBox.shrink();
                    return FollowRequestsBanner(
                      count: count,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const FollowRequestsPage()),
                      ),
                    );
                  },
                ),
                ..._buildSections(),
                if (_loadingMore)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
    );
  }
}
