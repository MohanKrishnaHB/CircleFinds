/// A light store search result (Amazon or Flipkart) — just enough to
/// render a picker tile.
class AmazonSearchResult {
  const AmazonSearchResult({
    required this.asin,
    required this.title,
    required this.image,
    this.link = '',
    this.source = 'amazon',
  });

  /// The store's own product id — an ASIN, or a Flipkart pid when
  /// [source] is 'flipkart'.
  final String asin;
  final String title;
  final String image;
  final String link;
  final String source;

  factory AmazonSearchResult.fromJson(Map<String, dynamic> json) {
    return AmazonSearchResult(
      asin: (json['asin'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      image: (json['image'] ?? '').toString(),
      link: (json['link'] ?? '').toString(),
      source: (json['source'] ?? 'amazon').toString(),
    );
  }
}

/// A fully-resolved product — either from an Amazon product page or the
/// Open Graph fallback for a non-Amazon link. Enough to show the compose
/// step immediately without another API round trip.
class ResolvedProduct {
  const ResolvedProduct({
    required this.source,
    this.externalId = '',
    required this.title,
    this.description = '',
    this.category = '',
    required this.image,
    this.link = '',
  });

  final String source;
  final String externalId;
  final String title;
  final String description;
  final String category;
  final String image;
  final String link;

  factory ResolvedProduct.fromJson(Map<String, dynamic> json) => ResolvedProduct(
        source: (json['source'] ?? 'other').toString(),
        externalId: (json['external_id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        description: (json['description'] ?? '').toString(),
        category: (json['category'] ?? '').toString(),
        image: (json['image'] ?? '').toString(),
        link: (json['link'] ?? '').toString(),
      );

  factory ResolvedProduct.fromAmazonSearchResult(AmazonSearchResult result) => ResolvedProduct(
        source: result.source,
        externalId: result.asin,
        title: result.title,
        image: result.image,
        link: result.link,
      );
}

/// The Amazon fallback detail view — a live, display-only lookup for a
/// product nobody in the user's network has reviewed yet.
class AmazonProductDetail {
  const AmazonProductDetail({
    required this.asin,
    required this.title,
    this.description = '',
    this.category = '',
    required this.image,
    this.link = '',
  });

  final String asin;
  final String title;
  final String description;
  final String category;
  final String image;
  final String link;

  factory AmazonProductDetail.fromJson(Map<String, dynamic> json) {
    return AmazonProductDetail(
      asin: (json['external_id'] ?? json['asin'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      image: (json['image'] ?? '').toString(),
      link: (json['link'] ?? '').toString(),
    );
  }
}

/// Result of resolving a pasted link via `/products/search-by-url/`.
class UrlLookupResult {
  const UrlLookupResult._({
    this.detailedProduct,
    this.searchResults,
  });

  factory UrlLookupResult.detailed(ResolvedProduct product) =>
      UrlLookupResult._(detailedProduct: product);

  factory UrlLookupResult.list(List<AmazonSearchResult> results) =>
      UrlLookupResult._(searchResults: results);

  factory UrlLookupResult.none() => const UrlLookupResult._();

  final ResolvedProduct? detailedProduct;
  final List<AmazonSearchResult>? searchResults;

  bool get isDetailed => detailedProduct != null;
  bool get isList => searchResults != null && searchResults!.isNotEmpty;
  bool get isEmpty => detailedProduct == null && (searchResults == null || searchResults!.isEmpty);

  factory UrlLookupResult.fromJson(Map<String, dynamic> json) {
    final type = (json['type'] ?? 'none').toString();
    switch (type) {
      case 'detailed':
      case 'fallback':
        final product = json['product'];
        if (product is Map<String, dynamic>) {
          return UrlLookupResult.detailed(ResolvedProduct.fromJson(product));
        }
        return UrlLookupResult.none();
      case 'list':
        final products = (json['products'] ?? []) as List<dynamic>;
        return UrlLookupResult.list(
          products.map((e) => AmazonSearchResult.fromJson(e as Map<String, dynamic>)).toList(),
        );
      default:
        return UrlLookupResult.none();
    }
  }
}
