/// One product card on Home or Search — a product, never a single review.
/// Carries its overall rating and review count across everyone on
/// CircleFinds. Cards from the viewer's circle (the following feed/search
/// section, requested with `group=product`) also name one reviewer — a
/// followed account, else the viewer — so the card can read "Priya and 3
/// others"; community cards leave the reviewer null and show a count only.
class CommunityProductSummary {
  const CommunityProductSummary({
    required this.productId,
    required this.title,
    required this.photo,
    required this.link,
    required this.reviewCount,
    this.averageRating,
    this.reviewerId,
    this.reviewerName,
    this.reviewerIsSelf = false,
  });

  final String productId;
  final String title;
  final String photo;
  final String link;
  final int reviewCount;
  final double? averageRating;
  final int? reviewerId;
  final String? reviewerName;
  final bool reviewerIsSelf;

  factory CommunityProductSummary.fromJson(Map<String, dynamic> json) => CommunityProductSummary(
        productId: (json['product_id'] ?? '').toString(),
        title: (json['product_title'] ?? '').toString(),
        photo: (json['product_photo'] ?? '').toString(),
        link: (json['product_link'] ?? '').toString(),
        reviewCount: (json['review_count'] as num?)?.toInt() ?? 0,
        averageRating: (json['average_rating'] as num?)?.toDouble(),
        reviewerId: (json['reviewer_id'] as num?)?.toInt(),
        reviewerName: json['reviewer_name']?.toString(),
        reviewerIsSelf: json['reviewer_is_self'] == true,
      );
}
