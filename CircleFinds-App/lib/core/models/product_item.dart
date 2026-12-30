class ProductItem {
  const ProductItem({
    required this.id,
    this.productId = '',
    required this.title,
    required this.link,
    required this.photo,
    required this.rating,
    required this.review,
    this.description = '',
    required this.ownerId,
    required this.ownerUserName,
    this.ownerProfilePhoto = '',
    required this.profileLink,
    this.ownerName = '',
    this.selfOwned = false,
  });

  final String id;
  final String productId;
  final String title;
  final String link;
  final String photo;
  final double rating;
  final String review;
  final String description;
  final int ownerId;
  final String ownerUserName;
  final String ownerProfilePhoto;
  final String profileLink;
  final String ownerName;
  final bool selfOwned;

  /// An "I use this" mark rather than a review: no stars, no text.
  bool get isUseMark => rating <= 0;

  factory ProductItem.fromJson(Map<String, dynamic> json) {
    final rawRating = json['product_rating'];
    return ProductItem(
      id: (json['id'] ?? '').toString(),
      productId: (json['product_id'] ?? '').toString(),
      title: (json['product_title'] ?? '').toString(),
      link: (json['product_link'] ?? '').toString(),
      photo: (json['product_photo'] ?? '').toString(),
      rating: rawRating is num
          ? rawRating.toDouble()
          : double.tryParse(rawRating?.toString() ?? '0') ?? 0,
      review: (json['product_review'] ?? '').toString(),
      description: (json['product_description'] ?? '').toString(),
      ownerId: json['owner_id'] is num
          ? (json['owner_id'] as num).toInt()
          : int.tryParse('${json['owner_id']}') ?? 0,
      ownerUserName: (json['owner_user_name'] ?? '').toString(),
      ownerProfilePhoto: (json['owner_profile_photo'] ?? '').toString(),
      profileLink: (json['profile_link'] ?? '').toString(),
      ownerName: (json['owner_name'] ?? '').toString(),
      selfOwned: json['selfOwned'] == true || json['self_owned'] == true,
    );
  }
}
