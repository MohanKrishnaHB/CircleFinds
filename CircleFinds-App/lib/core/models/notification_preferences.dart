/// The user's three push switches, one per notification tier (backend:
/// core.models.NotificationSettings). All on by default.
class NotificationPreferences {
  const NotificationPreferences({
    required this.answersAndRequests,
    required this.likesAndFollowers,
    required this.friendsAsks,
  });

  /// Tier 1: a friend reviewed something you asked about, follow requests.
  final bool answersAndRequests;

  /// Tier 2: likes on your reviews, new followers.
  final bool likesAndFollowers;

  /// Tier 3: friends asking for reviews (a daily digest at most).
  final bool friendsAsks;

  static const answersAndRequestsKey = 'answers_and_requests';
  static const likesAndFollowersKey = 'likes_and_followers';
  static const friendsAsksKey = 'friends_asks';

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) => NotificationPreferences(
        answersAndRequests: json[answersAndRequestsKey] != false,
        likesAndFollowers: json[likesAndFollowersKey] != false,
        friendsAsks: json[friendsAsksKey] != false,
      );
}
