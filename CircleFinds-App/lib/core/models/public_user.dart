/// Another account as seen through the follow graph: search results,
/// followers/following lists, and profile pages.
class PublicUser {
  const PublicUser({
    required this.id,
    required this.userName,
    required this.firstName,
    required this.lastName,
    required this.profilePhoto,
    required this.isPrivate,
    required this.isSelf,
    required this.followStatus,
    this.followsMe = false,
    this.inContacts = false,
    required this.followersCount,
    required this.followingCount,
    required this.productsCount,
  });

  final int id;
  final String userName;
  final String firstName;
  final String lastName;
  final String profilePhoto;
  final bool isPrivate;
  final bool isSelf;
  /// null = not following, 'pending' = request sent, 'accepted' = following.
  final String? followStatus;
  /// True when this person already follows me — lets the "Follow" button
  /// read "Follow Back" instead, so it's clear they've already made the
  /// first move.
  final bool followsMe;
  /// Their number is in my synced phone contacts — shown as "In your
  /// contacts" so I can tell they're someone I actually know.
  final bool inContacts;
  final int followersCount;
  final int followingCount;
  final int productsCount;

  String get displayName {
    final name = '$firstName $lastName'.trim();
    return name.isNotEmpty ? name : userName;
  }

  bool get isFollowing => followStatus == 'accepted';
  bool get isPending => followStatus == 'pending';

  /// Content is visible to us if the account is public, we already follow it,
  /// or it's our own profile.
  bool get contentVisibleToMe => isSelf || !isPrivate || isFollowing;

  PublicUser copyWith({String? followStatus, int? followersCount}) => PublicUser(
        id: id,
        userName: userName,
        firstName: firstName,
        lastName: lastName,
        profilePhoto: profilePhoto,
        isPrivate: isPrivate,
        isSelf: isSelf,
        followStatus: followStatus,
        followsMe: followsMe,
        inContacts: inContacts,
        followersCount: followersCount ?? this.followersCount,
        followingCount: followingCount,
        productsCount: productsCount,
      );

  factory PublicUser.fromJson(Map<String, dynamic> json) => PublicUser(
        id: json['id'] is num ? (json['id'] as num).toInt() : int.tryParse('${json['id']}') ?? 0,
        userName: (json['user_name'] ?? '').toString(),
        firstName: (json['first_name'] ?? '').toString(),
        lastName: (json['last_name'] ?? '').toString(),
        profilePhoto: (json['profile_photo'] ?? '').toString(),
        isPrivate: json['is_private'] == true,
        isSelf: json['is_self'] == true,
        followStatus: json['follow_status']?.toString(),
        followsMe: json['follows_me'] == true,
        inContacts: json['in_contacts'] == true,
        followersCount: (json['followers_count'] as num?)?.toInt() ?? 0,
        followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
        productsCount: (json['products_count'] as num?)?.toInt() ?? 0,
      );
}

class FollowRequest {
  const FollowRequest({required this.user, required this.requestedAt, required this.status});

  final PublicUser user;
  final String requestedAt;

  /// 'pending' = awaiting my response, 'accepted' = I already approved it.
  final String status;

  bool get isPending => status == 'pending';

  factory FollowRequest.fromJson(Map<String, dynamic> json) => FollowRequest(
        user: PublicUser.fromJson(json['user'] as Map<String, dynamic>),
        requestedAt: (json['requested_at'] ?? '').toString(),
        status: (json['status'] ?? 'pending').toString(),
      );
}
