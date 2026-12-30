import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import '../../core/state/session_controller.dart';
import 'user_profile_page.dart';
import '../../shared/widgets/state_swap.dart';
import '../../shared/widgets/skeleton.dart';

class FollowRequestsPage extends StatefulWidget {
  const FollowRequestsPage({super.key});

  @override
  State<FollowRequestsPage> createState() => _FollowRequestsPageState();
}

class _FollowRequestsPageState extends State<FollowRequestsPage> {
  List<FollowRequest> _requests = [];
  bool _loading = true;
  final Set<int> _busyIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = context.read<SessionController>();
    setState(() => _loading = true);
    final requests = await session.apiService.getFollowRequests(session.token);
    if (!mounted) return;
    setState(() {
      _requests = requests;
      _loading = false;
    });
  }

  Future<void> _respond(FollowRequest request, bool accept) async {
    final session = context.read<SessionController>();
    setState(() => _busyIds.add(request.user.id));
    final success = await session.apiService.respondToFollowRequest(
      session.token,
      request.user.id,
      accept,
    );
    if (!mounted) return;
    setState(() {
      _busyIds.remove(request.user.id);
      if (!success) return;
      if (!accept) {
        // Rejecting deletes the request server-side — drop it here too.
        _requests = _requests.where((r) => r.user.id != request.user.id).toList();
        return;
      }
      // Accepting keeps it in the list (now as an accepted entry) so a
      // "Follow Back" nudge can show right away, without a full reload.
      _requests = [
        for (final r in _requests)
          if (r.user.id == request.user.id)
            FollowRequest(user: r.user, requestedAt: r.requestedAt, status: 'accepted')
          else
            r,
      ];
    });
  }

  Future<void> _followBack(FollowRequest request) async {
    final session = context.read<SessionController>();
    setState(() => _busyIds.add(request.user.id));
    final followStatus = await session.apiService.followUser(session.token, request.user.id);
    if (!mounted) return;
    setState(() {
      _busyIds.remove(request.user.id);
      if (followStatus == null) return;
      _requests = [
        for (final r in _requests)
          if (r.user.id == request.user.id)
            FollowRequest(
              user: r.user.copyWith(followStatus: followStatus),
              requestedAt: r.requestedAt,
              status: r.status,
            )
          else
            r,
      ];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Follow Requests')),
      body: _loading
          ? const PersonListSkeleton()
          : _requests.isEmpty
              ? const Center(child: Text('No follow requests yet.'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    itemCount: _requests.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final request = _requests[index];
                      final busy = _busyIds.contains(request.user.id);
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundImage: request.user.profilePhoto.isNotEmpty
                              ? NetworkImage(request.user.profilePhoto)
                              : null,
                          child: request.user.profilePhoto.isEmpty
                              ? const Icon(Icons.person)
                              : null,
                        ),
                        title: Text(request.user.displayName),
                        subtitle: Text(
                          '@${request.user.userName}',
                          style: TextStyle(color: AppTheme.secondaryText),
                        ),
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => UserProfilePage(userId: request.user.id),
                          ),
                        ),
                        trailing: StateSwap(
                          stateKey: (
                            busy,
                            request.isPending,
                            request.user.isFollowing,
                            request.user.isPending,
                          ),
                          child: busy
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : _buildTrailing(request),
                        ),
                      );
                    },
                  ),
                ),
    );
  }

  Widget _buildTrailing(FollowRequest request) {
    if (request.isPending) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTheme.error,
              side: const BorderSide(color: AppTheme.error, width: 1.5),
            ),
            onPressed: () => _respond(request, false),
            child: const Text('Reject'),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => _respond(request, true),
            child: const Text('Accept'),
          ),
        ],
      );
    }

    // Already accepted my follower's request — offer to follow back unless
    // I already do (or already asked to, for a private account of theirs).
    if (request.user.isFollowing) {
      return Text(
        'Following',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
      );
    }
    if (request.user.isPending) {
      return OutlinedButton(
        onPressed: null,
        child: const Text('Requested'),
      );
    }
    return OutlinedButton(
      onPressed: () => _followBack(request),
      child: const Text('Follow Back'),
    );
  }
}
