/// A "seek" — a search that found no local results and is eligible to
/// surface to the seeker's followers. Identity fields are all null when
/// [attributed] is false; the server strips them, not the client.
class SeekItem {
  const SeekItem({
    required this.id,
    required this.attributed,
    this.seekerUserId,
    this.seekerUserName,
    this.seekerDisplayName,
    this.seekerProfilePhoto,
    required this.queryText,
    required this.createdAt,
    this.matchedProductId,
    this.matchedProductTitle,
    this.matchedProductPhoto,
    this.matchedProductLink,
    this.otherSeekersCount = 0,
    this.viewerAsked = false,
  });

  final int id;
  final bool attributed;
  final int? seekerUserId;
  final String? seekerUserName;
  final String? seekerDisplayName;
  final String? seekerProfilePhoto;
  final String queryText;
  final String createdAt;

  /// Set when this seek was created via "Ask Review" on a specific
  /// product's detail page, rather than a plain text query.
  final int? matchedProductId;
  final String? matchedProductTitle;
  final String? matchedProductPhoto;
  final String? matchedProductLink;

  /// How many more people you follow asked for the same thing — their asks
  /// are combined into this one, which names only the most recent asker.
  final int otherSeekersCount;

  /// Whether you're asking for this too.
  final bool viewerAsked;

  factory SeekItem.fromJson(Map<String, dynamic> json) => SeekItem(
        id: json['id'] is num
            ? (json['id'] as num).toInt()
            : int.tryParse('${json['id']}') ?? 0,
        attributed: json['attributed'] == true,
        seekerUserId: json['seeker_user_id'] is num
            ? (json['seeker_user_id'] as num).toInt()
            : null,
        seekerUserName: json['seeker_user_name']?.toString(),
        seekerDisplayName: json['seeker_display_name']?.toString(),
        seekerProfilePhoto: json['seeker_profile_photo']?.toString(),
        queryText: (json['query_text'] ?? '').toString(),
        createdAt: (json['created_at'] ?? '').toString(),
        matchedProductId: json['matched_product_id'] is num
            ? (json['matched_product_id'] as num).toInt()
            : null,
        matchedProductTitle: json['matched_product_title']?.toString(),
        matchedProductPhoto: json['matched_product_photo']?.toString(),
        matchedProductLink: json['matched_product_link']?.toString(),
        otherSeekersCount: json['other_seekers_count'] is num ? (json['other_seekers_count'] as num).toInt() : 0,
        viewerAsked: json['viewer_asked'] == true,
      );
}

/// One of the caller's own seek requests — a search they explicitly asked
/// their followers about (as opposed to an anonymous no-results search).
class MySeekItem {
  const MySeekItem({
    required this.id,
    required this.queryText,
    required this.createdAt,
    this.matchedProductId,
    this.matchedProductTitle,
    this.matchedProductPhoto,
    this.matchedProductLink,
  });

  final int id;
  final String queryText;
  final String createdAt;
  final int? matchedProductId;
  final String? matchedProductTitle;
  final String? matchedProductPhoto;
  final String? matchedProductLink;

  factory MySeekItem.fromJson(Map<String, dynamic> json) => MySeekItem(
        id: json['id'] is num
            ? (json['id'] as num).toInt()
            : int.tryParse('${json['id']}') ?? 0,
        queryText: (json['query_text'] ?? '').toString(),
        createdAt: (json['created_at'] ?? '').toString(),
        matchedProductId: json['matched_product_id'] is num
            ? (json['matched_product_id'] as num).toInt()
            : null,
        matchedProductTitle: json['matched_product_title']?.toString(),
        matchedProductPhoto: json['matched_product_photo']?.toString(),
        matchedProductLink: json['matched_product_link']?.toString(),
      );
}
