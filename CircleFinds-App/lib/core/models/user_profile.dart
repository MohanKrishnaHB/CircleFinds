class UserProfile {
  UserProfile({
    required this.id,
    required this.firstName,
    required this.lastName,
    required this.phoneNumber,
    required this.phoneNumberHash,
    required this.userName,
    required this.profilePhoto,
    required this.isPrivate,
    this.followersCount = 0,
    this.followingCount = 0,
    this.followingOrRequestedCount = 0,
    this.reviewsCount = 0,
    this.asksCount = 0,
    this.hasCompletedOnboarding = false,
    this.gender = '',
    this.dateOfBirth = '',
    this.regionCode = 'IN',
    this.countryCode = '91',
  });

  final int id;
  final String firstName;
  final String lastName;
  final String phoneNumber;
  final String phoneNumberHash;
  final String userName;
  final String profilePhoto;
  bool isPrivate;
  int followersCount;
  int followingCount;

  /// Following count including sent-but-not-yet-accepted requests — used
  /// only for onboarding's "follow 2 people" gate, where a private
  /// account's acceptance is out of the new user's control. Everywhere
  /// else in the app, use [followingCount] (accepted only).
  final int followingOrRequestedCount;
  final int reviewsCount;
  final int asksCount;

  /// Set once the backend confirms all three onboarding steps (follow/add
  /// review/ask review) have been cleared — app.dart's root gate checks
  /// this instead of re-deriving onboarding stage from the live counts
  /// above on every launch, so a count dipping back to zero later (e.g.
  /// deleting your only review) never forces onboarding again. Mutable so
  /// SessionController can flip it locally the moment the backend confirms,
  /// without needing a full profile reload.
  bool hasCompletedOnboarding;
  final String gender;
  final String dateOfBirth;
  final String regionCode;
  /// Phone dialing-code digits (e.g. "91"), from the backend's `country_code`
  /// — used to fill in a country code for contacts saved without one when
  /// normalizing phone numbers for contact-sync hashing.
  final String countryCode;

  String get displayName => '$firstName $lastName'.trim();

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        id: json['id'] is num ? (json['id'] as num).toInt() : int.tryParse('${json['id']}') ?? 0,
        firstName: (json['first_name'] ?? '').toString(),
        lastName: (json['last_name'] ?? '').toString(),
        phoneNumber: (json['phone_number'] ?? '').toString(),
        phoneNumberHash: (json['phone_number_hash'] ?? '').toString(),
        userName: (json['user_name'] ?? '').toString(),
        profilePhoto: (json['profile_photo'] ?? '').toString(),
        isPrivate: json['is_private'] == true,
        followersCount: (json['followers_count'] as num?)?.toInt() ?? 0,
        followingCount: (json['following_count'] as num?)?.toInt() ?? 0,
        followingOrRequestedCount:
            (json['following_or_requested_count'] as num?)?.toInt() ?? 0,
        reviewsCount: (json['reviews_count'] as num?)?.toInt() ?? 0,
        asksCount: (json['asks_count'] as num?)?.toInt() ?? 0,
        hasCompletedOnboarding: json['has_completed_onboarding'] == true,
        gender: (json['gender'] ?? '').toString(),
        dateOfBirth: (json['date_of_birth'] ?? '').toString(),
        regionCode: (json['regionCode'] ?? json['region_code'] ?? 'IN').toString(),
        countryCode: (json['country_code'] ?? '91').toString(),
      );
}
