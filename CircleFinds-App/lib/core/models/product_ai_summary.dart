/// The internet-review half of the AI Summary tab, as separate fields
/// (rather than one text blob) so each can be rendered/ordered/styled on
/// its own — overall rating first and highlighted, then expert verdict,
/// e-commerce ratings, and common pros/cons.
class InternetReviewSummary {
  const InternetReviewSummary({
    required this.overallRating,
    required this.expertVerdict,
    required this.ecommerceRatings,
    required this.pros,
    required this.cons,
  });

  final String overallRating;
  final String expertVerdict;
  final String ecommerceRatings;
  final String pros;
  final String cons;

  bool get isEmpty =>
      overallRating.isEmpty &&
      expertVerdict.isEmpty &&
      ecommerceRatings.isEmpty &&
      pros.isEmpty &&
      cons.isEmpty;

  static const empty = InternetReviewSummary(
    overallRating: '',
    expertVerdict: '',
    ecommerceRatings: '',
    pros: '',
    cons: '',
  );

  factory InternetReviewSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    return InternetReviewSummary(
      overallRating: (json['overall_rating'] ?? '').toString(),
      expertVerdict: (json['expert_verdict'] ?? '').toString(),
      ecommerceRatings: (json['ecommerce_ratings'] ?? '').toString(),
      pros: (json['pros'] ?? '').toString(),
      cons: (json['cons'] ?? '').toString(),
    );
  }
}

/// Result of `/products/<id>/ai-summary/` — the Product Detail page's AI
/// Summary tab. Both halves are cached on the backend and may lag behind —
/// their `*GeneratedAt` timestamps say when each was last actually
/// refreshed, not when this response was served.
class ProductAiSummary {
  const ProductAiSummary({
    required this.communitySummary,
    this.communityGeneratedAt,
    this.communityRefreshAvailable = false,
    required this.internetSummary,
    this.internetGeneratedAt,
    this.internetRefreshAvailable = false,
  });

  final String communitySummary;
  final DateTime? communityGeneratedAt;
  /// True once this half is old enough (AppConfig.ai_summary_community_refresh_days)
  /// to show a manual refresh button — independent of the review-count-
  /// triggered auto-refresh that already happens silently on the backend.
  final bool communityRefreshAvailable;

  final InternetReviewSummary internetSummary;
  final DateTime? internetGeneratedAt;
  final bool internetRefreshAvailable;

  factory ProductAiSummary.fromJson(Map<String, dynamic> json) => ProductAiSummary(
        communitySummary: (json['community_summary'] ?? '').toString(),
        communityGeneratedAt: DateTime.tryParse((json['community_generated_at'] ?? '').toString()),
        communityRefreshAvailable: json['community_refresh_available'] == true,
        internetSummary:
            InternetReviewSummary.fromJson(json['internet_summary'] as Map<String, dynamic>?),
        internetGeneratedAt: DateTime.tryParse((json['internet_generated_at'] ?? '').toString()),
        internetRefreshAvailable: json['internet_refresh_available'] == true,
      );

  bool get isEmpty => communitySummary.isEmpty && internetSummary.isEmpty;
}
