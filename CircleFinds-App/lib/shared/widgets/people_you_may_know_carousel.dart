import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import '../../core/state/session_controller.dart';
import 'see_all_card.dart';
import 'in_contacts_label.dart';
import 'state_swap.dart';
import 'sync_contacts_card.dart';

class PeopleYouMayKnowCarousel extends StatefulWidget {
  const PeopleYouMayKnowCarousel({
    super.key,
    required this.users,
    this.onUserTap,
    this.onContactsSynced,
    this.onSeeAll,
    this.maxVisible,
  });

  final List<PublicUser> users;
  final ValueChanged<PublicUser>? onUserTap;

  /// When set, a leading "sync contacts" card shows first in the row
  /// (hiding itself once contacts access is already granted), and this
  /// fires with the matched users once a sync completes.
  final ValueChanged<List<PublicUser>>? onContactsSynced;

  /// Optional "See All" link at the trailing end of the title row —
  /// navigates to the full People search.
  final VoidCallback? onSeeAll;

  /// Shows at most this many people; if there are more, the row ends with
  /// an arrow "See all" card (calling [onSeeAll]) instead.
  final int? maxVisible;

  @override
  State<PeopleYouMayKnowCarousel> createState() => _PeopleYouMayKnowCarouselState();
}

class _PeopleYouMayKnowCarouselState extends State<PeopleYouMayKnowCarousel> {
  late List<PublicUser> _users;
  final Set<int> _busyIds = {};
  // Optimistic default while the sync card's own permission check is
  // pending — only matters at all when a caller opted in via onContactsSynced.
  bool _showSyncCard = true;

  @override
  void initState() {
    super.initState();
    _users = _filterEligible(widget.users);
  }

  @override
  void didUpdateWidget(covariant PeopleYouMayKnowCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.users != widget.users) {
      _users = _filterEligible(widget.users);
    }
  }

  // Defensive client-side filter mirroring the backend's own exclusion of
  // users the viewer already has a follow relationship (incl. pending) with
  // — covers any edge case where stale/cached data slips through.
  List<PublicUser> _filterEligible(List<PublicUser> users) =>
      users.where((u) => u.followStatus == null).toList();

  Future<void> _follow(PublicUser user) async {
    final session = context.read<SessionController>();
    setState(() => _busyIds.add(user.id));
    final status = await session.apiService.followUser(session.token, user.id);
    if (!mounted) return;
    setState(() {
      _busyIds.remove(user.id);
      // Once a follow request is sent (pending) or auto-accepted, this
      // suggestion no longer belongs in "people you may know".
      if (status != null) {
        _users.removeWhere((u) => u.id == user.id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final showSyncCard = widget.onContactsSynced != null && _showSyncCard;
    if (_users.isEmpty && !showSyncCard) return const SizedBox.shrink();
    final maxVisible = widget.maxVisible;
    final visibleUsers =
        maxVisible != null && _users.length > maxVisible ? _users.take(maxVisible).toList() : _users;
    final showSeeAllCard = widget.onSeeAll != null && visibleUsers.length < _users.length;
    final leading = showSyncCard ? 1 : 0;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'People you may know',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: AppTheme.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (widget.onSeeAll != null)
                  TextButton(
                    onPressed: widget.onSeeAll,
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    ),
                    child: const Text('See All'),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 196,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: leading + visibleUsers.length + (showSeeAllCard ? 1 : 0),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                if (showSyncCard && index == 0) {
                  return SyncContactsCard(
                    compact: true,
                    onSynced: widget.onContactsSynced!,
                    onVisibilityChanged: (visible) {
                      if (mounted) setState(() => _showSyncCard = visible);
                    },
                  );
                }
                if (index == leading + visibleUsers.length) {
                  // Matches _SuggestionCard's default Card margin.
                  return Padding(
                    padding: const EdgeInsets.all(4),
                    child: SeeAllCard(onTap: widget.onSeeAll!, height: 188),
                  );
                }
                final user = visibleUsers[index - leading];
                return _SuggestionCard(
                  user: user,
                  busy: _busyIds.contains(user.id),
                  onTap: () => widget.onUserTap?.call(user),
                  onFollow: () => _follow(user),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.user,
    required this.busy,
    required this.onTap,
    required this.onFollow,
  });

  final PublicUser user;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onFollow;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.surface,
      elevation: 1.5,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          width: 132,
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundImage: user.profilePhoto.isNotEmpty
                    ? NetworkImage(user.profilePhoto)
                    : null,
                child: user.profilePhoto.isEmpty ? const Icon(Icons.person, size: 28) : null,
              ),
              const SizedBox(height: 8),
              Text(
                user.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText,
                    ),
              ),
              Text(
                '@${user.userName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppTheme.secondaryText,
                    ),
              ),
              if (user.inContacts) ...[
                const SizedBox(height: 2),
                const InContactsLabel(center: true),
              ],
              const Spacer(),
              SizedBox(
                width: double.infinity,
                height: 32,
                child: StateSwap(
                  stateKey: (user.followStatus, busy),
                  child: user.followStatus == null
                      ? FilledButton(
                          style: FilledButton.styleFrom(
                            padding: EdgeInsets.zero,
                            textStyle: const TextStyle(fontSize: 12),
                          ),
                          onPressed: busy ? null : onFollow,
                          child: busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : Text(user.followsMe ? 'Follow Back' : 'Follow'),
                        )
                      : OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            textStyle: const TextStyle(fontSize: 12),
                          ),
                          onPressed: null,
                          child: Text(user.isPending ? 'Requested' : 'Following'),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
