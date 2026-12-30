import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import '../../core/state/session_controller.dart';
import 'user_profile_page.dart';
import '../../shared/widgets/skeleton.dart';

/// Who has liked a review — same list layout as followers/following, just a
/// different source of PublicUsers.
class ReviewLikesPage extends StatefulWidget {
  const ReviewLikesPage({super.key, required this.reviewId});

  final String reviewId;

  @override
  State<ReviewLikesPage> createState() => _ReviewLikesPageState();
}

class _ReviewLikesPageState extends State<ReviewLikesPage> {
  late Future<List<PublicUser>> _future;

  @override
  void initState() {
    super.initState();
    final session = context.read<SessionController>();
    _future = session.apiService.getReviewLikes(session.token, widget.reviewId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Liked by')),
      body: FutureBuilder<List<PublicUser>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const PersonListSkeleton(trailing: false);
          }
          final users = snapshot.data ?? [];
          if (users.isEmpty) {
            return const Center(child: Text('No likes yet.'));
          }
          return ListView.separated(
            itemCount: users.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final user = users[index];
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage:
                      user.profilePhoto.isNotEmpty ? NetworkImage(user.profilePhoto) : null,
                  child: user.profilePhoto.isEmpty ? const Icon(Icons.person) : null,
                ),
                title: Text(user.displayName),
                subtitle: Text(
                  '@${user.userName}',
                  style: TextStyle(color: AppTheme.secondaryText),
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
    );
  }
}
