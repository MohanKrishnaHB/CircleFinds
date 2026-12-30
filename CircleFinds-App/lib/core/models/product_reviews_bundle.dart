import 'public_user.dart';

/// One reviewer's rating + comment on a product, as shown in the grouped
/// review lists on the product detail page.
class ReviewSummary {
  const ReviewSummary({
    required this.id,
    required this.rating,
    required this.reviewText,
    this.referralInfo = '',
    required this.createdAt,
    required this.ownerId,
    required this.ownerUserName,
    required this.ownerName,
    this.ownerProfilePhoto = '',
    this.viaUserId,
    this.viaUserDisplayName,
    this.likeCount = 0,
    this.likedByViewer = false,
  });

  final String id;
  final double rating;
  final String reviewText;
  /// A referral/affiliate link or coupon code the reviewer optionally
  /// pasted — which one it is gets inferred from its shape (http(s):// or
  /// not) by the UI, not stored separately.
  final String referralInfo;
  final String createdAt;
  final int ownerId;
  final String ownerUserName;
  final String ownerName;
  final String ownerProfilePhoto;

  /// Set only for second-degree entries: the mutual follow that connects
  /// the viewer to this reviewer (e.g. "Priya's friend").
  final int? viaUserId;
  final String? viaUserDisplayName;

  final int likeCount;
  final bool likedByViewer;

  /// An "I use this" mark rather than a review: no stars, no text.
  bool get isUseMark => rating <= 0;

  factory ReviewSummary.fromJson(Map<String, dynamic> json) {
    final rawRating = json['rating'];
    return ReviewSummary(
      id: (json['id'] ?? '').toString(),
      rating: rawRating is num
          ? rawRating.toDouble()
          : double.tryParse(rawRating?.toString() ?? '0') ?? 0,
      reviewText: (json['review_text'] ?? '').toString(),
      referralInfo: (json['referral_info'] ?? '').toString(),
      createdAt: (json['created_at'] ?? '').toString(),
      ownerId: json['owner_id'] is num
          ? (json['owner_id'] as num).toInt()
          : int.tryParse('${json['owner_id']}') ?? 0,
      ownerUserName: (json['owner_user_name'] ?? '').toString(),
      ownerName: (json['owner_name'] ?? '').toString(),
      ownerProfilePhoto: (json['owner_profile_photo'] ?? '').toString(),
      viaUserId: json['via_user_id'] is num ? (json['via_user_id'] as num).toInt() : null,
      viaUserDisplayName: json['via_user_display_name']?.toString(),
      likeCount: json['like_count'] is num ? (json['like_count'] as num).toInt() : 0,
      likedByViewer: json['liked_by_viewer'] == true,
    );
  }
}

/// Result of `/products/<id>/reviews/` — a product's reviews grouped by the
/// viewer's relationship to each reviewer.
class ProductReviewsBundle {
  const ProductReviewsBundle({
    required this.productId,
    required this.productTitle,
    required this.productPhoto,
    this.productLink = '',
    this.averageRating,
    this.reviewCount = 0,
    this.yourReview,
    this.following = const [],
    this.secondDegree = const [],
    this.public = const [],
    this.alreadyAskedForReview = false,
    this.seekingReviewers = const [],
    this.communitySeekersCount = 0,
    this.privateReviewers = const [],
    this.lockedCount = 0,
  });

  final String productId;
  final String productTitle;
  final String productPhoto;
  final String productLink;

  /// Across every review on CircleFinds, private accounts included — kept
  /// on the product by the backend. Null when there are no reviews.
  final double? averageRating;
  final int reviewCount;

  final ReviewSummary? yourReview;
  final List<ReviewSummary> following;
  final List<ReviewSummary> secondDegree;
  final List<ReviewSummary> public;
  final bool alreadyAskedForReview;

  /// The people you follow who have asked to be reviewed on this exact
  /// product via "Ask Review" — and you last, if you have too.
  final List<PublicUser> seekingReviewers;

  /// How many people you don't follow have asked too — never named.
  final int communitySeekersCount;

  /// Private accounts who reviewed this product but the viewer doesn't
  /// follow — identity only (name/avatar/follow status); their rating and
  /// review text stay hidden until followed.
  final List<PublicUser> privateReviewers;

  /// Guest preview only: how many reviews exist beyond the ones in [public],
  /// shown behind a login prompt.
  final int lockedCount;

  /// Result of `/public/products/<id>/` — the logged-out preview. Its few
  /// public-account reviews land in [public]; they carry no owner id.
  factory ProductReviewsBundle.fromPublicJson(Map<String, dynamic> json) {
    final product = (json['product'] ?? {}) as Map<String, dynamic>;
    return ProductReviewsBundle(
      productId: (product['id'] ?? '').toString(),
      productTitle: (product['product_title'] ?? '').toString(),
      productPhoto: (product['product_photo'] ?? '').toString(),
      productLink: (product['product_link'] ?? '').toString(),
      averageRating: product['average_rating'] is num
          ? (product['average_rating'] as num).toDouble()
          : null,
      reviewCount: product['review_count'] is num
          ? (product['review_count'] as num).toInt()
          : 0,
      public: ((json['reviews'] ?? []) as List<dynamic>)
          .map((e) => ReviewSummary.fromJson(e as Map<String, dynamic>))
          .toList(),
      lockedCount: json['locked_count'] is num ? (json['locked_count'] as num).toInt() : 0,
    );
  }

  factory ProductReviewsBundle.fromJson(Map<String, dynamic> json) {
    final product = (json['product'] ?? {}) as Map<String, dynamic>;
    List<ReviewSummary> parseList(String key) => ((json[key] ?? []) as List<dynamic>)
        .map((e) => ReviewSummary.fromJson(e as Map<String, dynamic>))
        .toList();

    final rawYourReview = json['your_review'];
    return ProductReviewsBundle(
      productId: (product['id'] ?? '').toString(),
      productTitle: (product['product_title'] ?? '').toString(),
      productPhoto: (product['product_photo'] ?? '').toString(),
      productLink: (product['product_link'] ?? '').toString(),
      averageRating: product['average_rating'] is num
          ? (product['average_rating'] as num).toDouble()
          : null,
      reviewCount: product['review_count'] is num
          ? (product['review_count'] as num).toInt()
          : 0,
      yourReview: rawYourReview is Map<String, dynamic>
          ? ReviewSummary.fromJson(rawYourReview)
          : null,
      following: parseList('following'),
      secondDegree: parseList('second_degree'),
      public: parseList('public'),
      alreadyAskedForReview: json['already_asked_for_review'] == true,
      seekingReviewers: ((json['seeking_reviewers'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList(),
      communitySeekersCount: json['community_seekers_count'] is num ? (json['community_seekers_count'] as num).toInt() : 0,
      privateReviewers: ((json['private_reviewers'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
