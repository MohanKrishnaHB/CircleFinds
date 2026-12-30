enum NotificationType {
  reviewAdded,
  askPosted,
  askAnswered,
  followRequest,
  followAccepted,
  newFollower,
  reviewLiked,
  unknown,
}

NotificationType _typeFromJson(String? raw) {
  switch (raw) {
    case 'review_added':
      return NotificationType.reviewAdded;
    case 'ask_posted':
      return NotificationType.askPosted;
    case 'ask_answered':
      return NotificationType.askAnswered;
    case 'follow_request':
      return NotificationType.followRequest;
    case 'follow_accepted':
      return NotificationType.followAccepted;
    case 'new_follower':
      return NotificationType.newFollower;
    case 'review_liked':
      return NotificationType.reviewLiked;
    default:
      return NotificationType.unknown;
  }
}

/// One row in the Notifications page. Written server-side at the moment the
/// triggering action happens (core/healper.py), not derived live, so [read]
/// is durable across app sessions. The same rows drive push notifications.
class NotificationItem {
  const NotificationItem({
    required this.id,
    required this.type,
    required this.createdAt,
    required this.read,
    required this.actorId,
    required this.actorUserName,
    required this.actorName,
    required this.actorProfilePhoto,
    this.productId,
    this.productTitle,
    this.productPhoto,
    this.queryText,
  });

  final int id;
  final NotificationType type;
  final String createdAt;
  final bool read;
  final int actorId;
  final String actorUserName;
  final String actorName;
  final String actorProfilePhoto;

  /// The product this notification is about — null for an ask that never
  /// matched a specific product (a plain-text ask).
  final int? productId;
  final String? productTitle;
  final String? productPhoto;

  /// Set for asks ([NotificationType.askPosted], and the ask behind an
  /// [NotificationType.askAnswered]).
  final String? queryText;

  factory NotificationItem.fromJson(Map<String, dynamic> json) => NotificationItem(
        id: json['id'] is num ? (json['id'] as num).toInt() : int.tryParse('${json['id']}') ?? 0,
        type: _typeFromJson(json['type']?.toString()),
        createdAt: (json['created_at'] ?? '').toString(),
        read: json['read'] == true,
        actorId: json['actor_id'] is num ? (json['actor_id'] as num).toInt() : 0,
        actorUserName: (json['actor_user_name'] ?? '').toString(),
        actorName: (json['actor_name'] ?? '').toString(),
        actorProfilePhoto: (json['actor_profile_photo'] ?? '').toString(),
        productId: json['product_id'] is num ? (json['product_id'] as num).toInt() : null,
        productTitle: json['product_title']?.toString(),
        productPhoto: json['product_photo']?.toString(),
        queryText: json['query_text']?.toString(),
      );
}
