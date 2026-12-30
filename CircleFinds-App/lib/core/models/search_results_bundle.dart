import 'amazon_product.dart';
import 'community_product_summary.dart';

/// Result of `/search/` — up to three ranked sections instead of one flat
/// list. `seekId` is populated for any non-empty query (whether or not local
/// results exist, so the app can offer "ask your friends" either way);
/// `amazonFallback` is only populated on the no-local-results path. Both
/// `following` and `public` are one card per product; `public` names no
/// reviewer (it can include private accounts' reviews, anonymized) and
/// leaves out products already under `following`.
class SearchResultsBundle {
  const SearchResultsBundle({
    required this.query,
    this.following = const [],
    this.public = const [],
    this.amazonFallback,
    required this.hasLocalResults,
    this.seekId,
  });

  final String query;
  final List<CommunityProductSummary> following;
  final List<CommunityProductSummary> public;
  final List<AmazonSearchResult>? amazonFallback;
  final bool hasLocalResults;
  final int? seekId;

  factory SearchResultsBundle.empty(String query) => SearchResultsBundle(
        query: query,
        hasLocalResults: false,
      );

  factory SearchResultsBundle.fromJson(Map<String, dynamic> json) {
    List<CommunityProductSummary> parse(String key) => ((json[key] ?? []) as List<dynamic>)
        .map((e) => CommunityProductSummary.fromJson(e as Map<String, dynamic>))
        .toList();

    final rawFallback = json['amazon_fallback'];
    return SearchResultsBundle(
      query: (json['query'] ?? '').toString(),
      following: parse('following'),
      public: parse('public'),
      amazonFallback: rawFallback is List
          ? rawFallback
              .map((e) => AmazonSearchResult.fromJson(e as Map<String, dynamic>))
              .toList()
          : null,
      hasLocalResults: json['has_local_results'] == true,
      seekId: json['seek_id'] is num ? (json['seek_id'] as num).toInt() : null,
    );
  }
}
