import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../shared/widgets/in_contacts_label.dart';
import '../../core/models/public_user.dart';
import '../../core/state/session_controller.dart';
import 'user_profile_page.dart';
import '../../shared/widgets/skeleton.dart';

enum FollowListMode { followers, following }

class FollowListPage extends StatefulWidget {
  const FollowListPage({
    super.key,
    required this.userId,
    required this.title,
    required this.mode,
  });

  final int userId;
  final String title;
  final FollowListMode mode;

  @override
  State<FollowListPage> createState() => _FollowListPageState();
}

class _FollowListPageState extends State<FollowListPage> {
  late Future<List<PublicUser>> _future;
  final _query = TextEditingController();

  @override
  void initState() {
    super.initState();
    _future = _load();
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<List<PublicUser>> _load() {
    final session = context.read<SessionController>();
    return widget.mode == FollowListMode.followers
        ? session.apiService.getFollowers(session.token, widget.userId)
        : session.apiService.getFollowing(session.token, widget.userId);
  }

  List<PublicUser> _filter(List<PublicUser> users) {
    final query = _query.text.trim().toLowerCase();
    if (query.isEmpty) return users;
    return users
        .where((user) =>
            user.displayName.toLowerCase().contains(query) ||
            user.userName.toLowerCase().contains(query))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                controller: _query,
                style: const TextStyle(fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Search',
                  hintStyle: const TextStyle(fontSize: 14),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 20),
                          onPressed: () => setState(() => _query.clear()),
                        ),
                ),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<PublicUser>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const PersonListSkeleton();
                  }
                  final allUsers = snapshot.data ?? [];
                  if (allUsers.isEmpty) {
                    return Center(
                      child: Text(
                        widget.mode == FollowListMode.followers
                            ? 'No followers yet.'
                            : 'Not following anyone yet.',
                      ),
                    );
                  }
                  final users = _filter(allUsers);
                  if (users.isEmpty) {
                    return const Center(child: Text('No matching people found.'));
                  }
                  return ListView.separated(
                    itemCount: users.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final user = users[index];
                      return ListTile(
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
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => UserProfilePage(userId: user.id)),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
