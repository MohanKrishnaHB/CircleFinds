import 'amazon_product.dart';

/// A lightweight product reference for the Add-Review page's suggestion
/// grid — unlike [ProductItem], it carries no review/owner data, since it
/// represents either an already-cataloged product with zero reviews yet
/// (from the browse list) or an Amazon search result that may not even
/// exist as a Product row yet.
class ProductSuggestion {
  const ProductSuggestion({
    this.id,
    required this.title,
    this.photo = '',
    this.link = '',
    this.source = 'other',
    this.externalId = '',
    this.seekingName,
    this.seekingCount = 0,
    this.alreadyAsked = false,
  });

  /// Set when this is already a real catalog product (from the browse
  /// list) — null means it's an Amazon search result still needing
  /// `resolveProduct` before it has a real id.
  final int? id;

  final String title;
  final String photo;
  final String link;
  final String source;
  final String externalId;

  /// One representative name from your circle who's asked for a review of
  /// this product (browse list only — Amazon results have no seeks yet).
  final String? seekingName;
  final int seekingCount;

  /// Whether the viewer themselves has an open ask on this product (browse
  /// list only — Amazon results aren't real catalog products yet).
  final bool alreadyAsked;

  factory ProductSuggestion.fromBrowseJson(Map<String, dynamic> json) => ProductSuggestion(
        id: json['id'] is num
            ? (json['id'] as num).toInt()
            : int.tryParse('${json['id']}'),
        title: (json['product_title'] ?? '').toString(),
        photo: (json['product_photo'] ?? '').toString(),
        link: (json['product_link'] ?? '').toString(),
        seekingName: json['seeking_name']?.toString(),
        seekingCount: json['seeking_count'] is num ? (json['seeking_count'] as num).toInt() : 0,
        alreadyAsked: json['already_asked'] == true,
      );

  factory ProductSuggestion.fromAmazonSearchResult(AmazonSearchResult result) => ProductSuggestion(
        title: result.title,
        photo: result.image,
        link: result.link,
        source: result.source,
        externalId: result.asin,
      );
}
