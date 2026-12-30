import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import '../config/app_config.dart';
import '../config/screenshot_mode.dart';
import '../models/amazon_product.dart';
import '../models/app_version_requirement.dart';
import '../models/community_product_summary.dart';
import '../models/notification_item.dart';
import '../models/notification_preferences.dart';
import '../models/product_ai_summary.dart';
import '../models/product_item.dart';
import '../models/product_reviews_bundle.dart';
import '../models/product_suggestion.dart';
import '../models/public_user.dart';
import '../models/remote_config.dart';
import '../models/search_results_bundle.dart';
import '../models/seek_item.dart';

class ApiService {
  /// A response body, with personal fields swapped out in screenshot mode.
  static dynamic _decode(String body) => ScreenshotMode.anonymize(jsonDecode(body));

  String lastErrorMessage = '';

  Uri _uri(String path, [Map<String, dynamic>? params]) {
    final uri = Uri.parse('${AppConfig.baseUrl}$path');
    if (params == null || params.isEmpty) return uri;
    return uri.replace(
      queryParameters: params.map(
        (key, value) => MapEntry(key, value.toString()),
      ),
    );
  }

  Map<String, String> _headers(String token, {bool json = false}) => {
        'Authorization': 'Bearer $token',
        if (json) 'Content-Type': 'application/json',
      };

  Future<Map<String, dynamic>?> getSelfUser(String token) async {
    final response = await http.get(_uri('/self/'), headers: _headers(token));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _decode(response.body) as Map<String, dynamic>;
    }
    return null;
  }

  /// One-way flag set once app.dart's root gate determines all three
  /// onboarding steps are cleared, so it never has to re-derive onboarding
  /// stage from live counts again on a later launch. Best-effort — the
  /// caller optimistically updates local state regardless of success here.
  Future<bool> completeOnboarding(String token) async {
    final response = await http.post(
      _uri('/user/complete-onboarding/'),
      headers: _headers(token, json: true),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  Future<RemoteAppConfig> getAppConfig(String token) async {
    final response = await http.get(_uri('/config/'), headers: _headers(token));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return RemoteAppConfig.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    return RemoteAppConfig.fallback;
  }

  /// No token — must work before Firebase auth even initializes, and for
  /// logged-out users, since the "update required" gate applies either way.
  Future<AppVersionRequirement> getAppVersionRequirement() async {
    try {
      final response = await http.get(_uri('/app-version/'));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return AppVersionRequirement.fromJson(_decode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {
      // Offline or backend unreachable — fail open, never block the app
      // on a network hiccup.
    }
    return AppVersionRequirement.fallback;
  }

  /// Returns (available, reason). `reason` explains why not, when unavailable.
  Future<({bool available, String reason})> checkUsernameAvailable(
    String token,
    String username,
  ) async {
    final response = await http.get(
      _uri('/users/check-username/', {'username': username}),
      headers: _headers(token),
    );
    try {
      final body = _decode(response.body) as Map<String, dynamic>;
      return (
        available: body['available'] == true,
        reason: (body['reason'] ?? '').toString(),
      );
    } catch (_) {
      return (available: false, reason: 'Unable to check username right now.');
    }
  }

  Future<bool> deleteSelfUser(String token) async {
    var response = await http.delete(
      _uri('/user/delete/'),
      headers: _headers(token),
    );
    if (response.statusCode == 404 || response.statusCode == 405) {
      response = await http.delete(
        _uri('/self/'),
        headers: _headers(token),
      );
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  // -------------------- ADD-REVIEW FLOW: STORE SEARCH --------------------

  /// Amazon results, with Flipkart's mixed into the first page.
  Future<List<AmazonSearchResult>> searchAmazonProducts(String token, String query,
      {int page = 1}) async {
    final response = await http.get(
      _uri('/products/search/', {'q': query, 'page': page, 'sources': 'amazon,flipkart'}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['products'] ?? []) as List<dynamic>)
          .map((e) => AmazonSearchResult.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    _captureError(response);
    return [];
  }

  Future<UrlLookupResult> searchProductByUrl(String token, String url) async {
    final response = await http.get(
      _uri('/products/search-by-url/', {'url': url}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return UrlLookupResult.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    _captureError(response);
    return UrlLookupResult.none();
  }

  /// Submits a review. Pass `product` to upsert the shared Product from
  /// search/link/Amazon fields (the usual Add-Review flow), or `productId`
  /// when the product is already known (e.g. the product detail page's
  /// inline form) — that path skips product resolution entirely.
  Future<Map<String, dynamic>?> submitReview({
    required String token,
    required double rating,
    required String reviewText,
    String referralInfo = '',
    ResolvedProduct? product,
    int? productId,
  }) async {
    final response = await http.post(
      _uri('/reviews/'),
      headers: _headers(token, json: true),
      body: jsonEncode({
        'rating': rating,
        'review_text': reviewText,
        'referral_info': referralInfo,
        if (productId != null) 'product_id': productId,
        if (product != null) ...{
          'source': product.source,
          'external_id': product.externalId,
          'title': product.title,
          'description': product.description,
          'image': product.image,
          'link': product.link,
        },
      }),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return _decode(response.body) as Map<String, dynamic>;
    }
    _captureError(response);
    return null;
  }

  /// Get-or-creates a Product from search/link/Amazon fields without
  /// submitting a review — used by the Add-Review page so tapping "Add
  /// Review" on a not-yet-cataloged result can hand off straight to
  /// ProductDetailPage's inline review form.
  Future<int?> resolveProduct(
    String token, {
    required String source,
    String externalId = '',
    required String title,
    String description = '',
    String image = '',
    String link = '',
  }) async =>
      (await resolveProductWithStatus(
        token,
        source: source,
        externalId: externalId,
        title: title,
        description: description,
        image: image,
        link: link,
      ))?.id;

  /// [resolveProduct], plus whether this call just created the product
  /// (rather than finding an existing one) — a product made from a pasted
  /// link may have wrong fetched details, which the app offers to fix.
  Future<({int id, bool created})?> resolveProductWithStatus(
    String token, {
    required String source,
    String externalId = '',
    required String title,
    String description = '',
    String image = '',
    String link = '',
  }) async {
    final response = await http.post(
      _uri('/products/resolve/'),
      headers: _headers(token, json: true),
      body: jsonEncode({
        'source': source,
        'external_id': externalId,
        'title': title,
        'description': description,
        'image': image,
        'link': link,
      }),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final id = body['product_id'];
      return id is num ? (id: id.toInt(), created: body['created'] == true) : null;
    }
    _captureError(response);
    return null;
  }

  /// Paginated catalog products for the Add-Review page's default
  /// (pre-search) grid, excluding ones the caller already reviewed.
  Future<({List<ProductSuggestion> items, bool hasMore})> browseProducts(
    String token, {
    int pageNumber = 0,
    int pageSize = 20,
  }) async {
    final response = await http.get(
      _uri('/products/browse/', {'page_number': pageNumber, 'page_size': pageSize}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final items = ((body['products'] ?? []) as List<dynamic>)
          .map((e) => ProductSuggestion.fromBrowseJson(e as Map<String, dynamic>))
          .toList();
      return (items: items, hasMore: body['has_more'] == true);
    }
    return (items: <ProductSuggestion>[], hasMore: false);
  }

  /// Paginated "from the community" filler for the home feed — aggregated
  /// per product (a review count, not identity) from people the viewer
  /// doesn't follow, excluding products already in the following feed.
  Future<({List<CommunityProductSummary> items, bool hasMore})> getCommunityFeed(
    String token, {
    int pageNumber = 0,
    int pageSize = 20,
  }) async {
    final response = await http.get(
      _uri('/feed/community/', {'page_number': pageNumber, 'page_size': pageSize}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final items = ((body['products'] ?? []) as List<dynamic>)
          .map((e) => CommunityProductSummary.fromJson(e as Map<String, dynamic>))
          .toList();
      return (items: items, hasMore: body['has_more'] == true);
    }
    return (items: <CommunityProductSummary>[], hasMore: false);
  }

  // --- Guest (logged-out) endpoints — no Authorization header. ---

  Future<({List<CommunityProductSummary> items, bool hasMore})> getPublicFeed({
    int pageNumber = 0,
    int pageSize = 20,
  }) async {
    try {
      final response = await http.get(
        _uri('/public/feed/', {'page_number': pageNumber, 'page_size': pageSize}),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final body = _decode(response.body) as Map<String, dynamic>;
        final items = ((body['products'] ?? []) as List<dynamic>)
            .map((e) => CommunityProductSummary.fromJson(e as Map<String, dynamic>))
            .toList();
        return (items: items, hasMore: body['has_more'] == true);
      }
    } catch (_) {
      // Offline — the caller shows an empty feed.
    }
    return (items: <CommunityProductSummary>[], hasMore: false);
  }

  /// Logged-out search: CircleFinds products only, returned in the
  /// community (`public`) section — no Amazon fallback, no seek.
  Future<SearchResultsBundle> searchPublicProducts(String query) async {
    try {
      final response = await http.get(_uri('/public/search/', {'q': query}));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final body = _decode(response.body) as Map<String, dynamic>;
        final items = ((body['products'] ?? []) as List<dynamic>)
            .map((e) => CommunityProductSummary.fromJson(e as Map<String, dynamic>))
            .toList();
        return SearchResultsBundle(
          query: (body['query'] ?? query).toString(),
          public: items,
          hasLocalResults: items.isNotEmpty,
        );
      }
    } catch (_) {
      // Offline — fall through to an empty result.
    }
    return SearchResultsBundle.empty(query);
  }

  Future<ProductReviewsBundle?> getPublicProduct(String productId) async {
    try {
      final response = await http.get(_uri('/public/products/$productId/'));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ProductReviewsBundle.fromPublicJson(_decode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {
      // Offline — the page shows its usual load failure.
    }
    return null;
  }

  /// Stored internet pros/cons only — never triggers generation, so it's
  /// fast and needs none of the generous timeout the logged-in call uses.
  Future<ProductAiSummary?> getPublicAiSummary(String productId) async {
    try {
      final response = await http.get(_uri('/public/products/$productId/ai-summary/'));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ProductAiSummary.fromJson(_decode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {
      // Offline — caller shows a retry affordance.
    }
    return null;
  }

  /// Toggles the caller's like on a review.
  Future<({bool liked, int likeCount})> toggleReviewLike(String token, String reviewId) async {
    final response = await http.post(
      _uri('/reviews/$reviewId/like/'),
      headers: _headers(token, json: true),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return (liked: body['liked'] == true, likeCount: (body['like_count'] as num?)?.toInt() ?? 0);
    }
    _captureError(response);
    return (liked: false, likeCount: 0);
  }

  /// Who has liked a review, most recent first.
  Future<List<PublicUser>> getReviewLikes(String token, String reviewId) async {
    final response = await http.get(
      _uri('/reviews/$reviewId/likes/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Toggles the caller's "Ask Review" request for a specific product.
  Future<bool> toggleProductAsk(String token, int productId) async {
    final response = await http.post(
      _uri('/products/$productId/ask-review/'),
      headers: _headers(token, json: true),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return body['asked'] == true;
    }
    _captureError(response);
    return false;
  }

  /// Toggles the caller's "I use this" mark on a product; true if they now
  /// use it, null if the request failed.
  Future<bool?> toggleProductUse(String token, int productId) async {
    final response = await http.post(
      _uri('/products/$productId/use/'),
      headers: _headers(token, json: true),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return body['uses'] == true;
    }
    _captureError(response);
    return null;
  }

  /// Uploads a photo the user picked for a manually-added product and
  /// returns its URL — submitted afterward as a normal product `image` URL,
  /// same as one resolved from Amazon or Open Graph.
  Future<String?> uploadProductPhoto(String token, XFile photo) async {
    final response = await _multipartRequest(
      token: token,
      path: '/products/upload-photo/',
      method: 'POST',
      fields: const {},
      fileField: 'photo',
      file: photo,
    );
    return response?['url'] as String?;
  }

  /// Corrects a product's name and/or photo (when details fetched from a
  /// pasted link came out wrong). Returns the saved details, or null on
  /// failure — e.g. once others have reviewed it ([lastErrorMessage] says).
  Future<({String title, String photo})?> updateProductDetails(
    String token,
    int productId, {
    String? title,
    XFile? photo,
  }) async {
    final response = await _multipartRequest(
      token: token,
      path: '/products/$productId/details/',
      method: 'POST',
      fields: {'title': ?title},
      fileField: 'photo',
      file: photo,
    );
    if (response == null) return null;
    return (title: (response['title'] ?? '').toString(), photo: (response['photo'] ?? '').toString());
  }

  /// Products the viewer and the people they follow reviewed — one card per
  /// product, most recently reviewed first.
  Future<List<CommunityProductSummary>> fetchFeed(String token,
      {int pageNumber = 0, int pageSize = 10}) async {
    final response = await http.get(
      _uri('/feed/', {
        'page_number': pageNumber,
        'page_size': pageSize,
        'group': 'product',
      }),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['products'] ?? []) as List<dynamic>)
          .map((e) => CommunityProductSummary.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<SearchResultsBundle> searchProducts(String token, String query,
      {int pageNumber = 0, int pageSize = 10, int amazonPage = 1}) async {
    final response = await http.get(
      _uri('/search/', {
        'q': query,
        'page_number': pageNumber,
        'page_size': pageSize,
        'amazon_page': amazonPage,
        'group': 'product',
      }),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return SearchResultsBundle.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    _captureError(response);
    return SearchResultsBundle.empty(query);
  }

  /// Up to 8 suggested query strings; empty for `query` under 2 chars,
  /// mirroring the backend's own minimum.
  Future<List<String>> getProductSuggestions(String token, String query) async {
    final response = await http.get(
      _uri('/products/suggest/', {'q': query}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['suggestions'] ?? []) as List<dynamic>).map((e) => e.toString()).toList();
    }
    _captureError(response);
    return [];
  }

  // -------------------- SEARCH & SEEK --------------------

  /// One page of open asks from people the caller follows.
  Future<({List<SeekItem> items, bool hasMore})> getFollowingSeeks(
    String token, {
    int pageNumber = 0,
    int pageSize = 20,
  }) async {
    final response = await http.get(
      _uri('/seeks/following/', {'page_number': pageNumber, 'page_size': pageSize}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final items = ((body['seeks'] ?? []) as List<dynamic>)
          .map((e) => SeekItem.fromJson(e as Map<String, dynamic>))
          .toList();
      return (items: items, hasMore: body['has_more'] == true);
    }
    return (items: <SeekItem>[], hasMore: false);
  }

  /// Another user's open asks, for the Asks tab on their profile — empty
  /// when their account is private and the caller doesn't follow them.
  Future<List<SeekItem>> getUserSeeks(String token, int userId) async {
    final response = await http.get(
      _uri('/users/$userId/seeks/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['seeks'] ?? []) as List<dynamic>)
          .map((e) => SeekItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// The caller's own seek requests — ones they explicitly asked their
  /// followers about, most recent first.
  Future<List<MySeekItem>> getMySeeks(String token) async {
    final response = await http.get(
      _uri('/seeks/mine/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['seeks'] ?? []) as List<dynamic>)
          .map((e) => MySeekItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    _captureError(response);
    return [];
  }

  /// Voluntarily creating a seek request directly (not via a search that
  /// came up empty) — this is immediately marked "asked", since typing it
  /// here is itself the consent to show followers who's asking.
  Future<MySeekItem?> createSeekRequest(
    String token,
    String queryText, {
    int? matchedProductId,
  }) async {
    final response = await http.post(
      _uri('/seeks/'),
      headers: _headers(token, json: true),
      body: jsonEncode({
        'query_text': queryText,
        if (matchedProductId != null) 'matched_product_id': matchedProductId,
      }),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      final body = _decode(response.body) as Map<String, dynamic>;
      return MySeekItem.fromJson(body['seek'] as Map<String, dynamic>);
    }
    _captureError(response);
    return null;
  }

  /// Tapping "Ask for Review" — one-way, idempotent server-side.
  Future<bool> askForReview(String token, int seekId) async {
    final response = await http.post(
      _uri('/seeks/$seekId/ask/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<bool> submitFeedback(String token, String message) async {
    final response = await http.post(
      _uri('/feedback/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'message': message}),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  /// [contentType] is one of 'review', 'seek_request', 'user'.
  Future<bool> reportContent(
    String token,
    String contentType,
    int objectId, {
    String reason = '',
  }) async {
    final response = await http.post(
      _uri('/report/'),
      headers: _headers(token, json: true),
      body: jsonEncode({
        'content_type': contentType,
        'object_id': objectId,
        'reason': reason,
      }),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<bool> blockUser(String token, int userId) async {
    final response = await http.post(
      _uri('/users/$userId/block/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<bool> unblockUser(String token, int userId) async {
    final response = await http.delete(
      _uri('/users/$userId/block/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<AmazonProductDetail?> getAmazonProductDetail(String token, String asin) async {
    final response = await http.get(
      _uri('/products/amazon-detail/$asin/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final product = body['product'];
      if (product is Map<String, dynamic>) {
        return AmazonProductDetail.fromJson(product);
      }
      return null;
    }
    _captureError(response);
    return null;
  }

  /// Rewords one of your own asks. Returns the updated ask, or null with
  /// [lastErrorMessage] set (e.g. you're already asking about that).
  Future<SeekItem?> updateSeek(String token, int seekId, String queryText) async {
    final response = await http.patch(
      _uri('/seeks/$seekId/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'query_text': queryText}),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      final body = _decode(response.body) as Map<String, dynamic>;
      return SeekItem.fromJson(body['seek'] as Map<String, dynamic>);
    }
    _captureError(response);
    return null;
  }

  Future<bool> dismissSeek(String token, int seekId) async {
    final response = await http.delete(
      _uri('/seeks/$seekId/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<List<ProductItem>> fetchMyProducts(String token,
      {String search = '', int pageNumber = 0, int pageSize = 10, int? userId}) async {
    final response = await http.get(
      _uri('/reviews/', {
        'search': search,
        'page_number': pageNumber,
        'page_size': pageSize,
        'user_id': ?userId,
      }),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['products'] ?? []) as List<dynamic>)
          .map((e) => ProductItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>?> getProductDetail(String token, String id) async {
    final response = await http.get(
      _uri('/reviews/$id/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return _decode(response.body) as Map<String, dynamic>;
    }
    return null;
  }

  Future<ProductReviewsBundle?> getProductReviews(String token, String productId) async {
    final response = await http.get(
      _uri('/products/$productId/reviews/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return ProductReviewsBundle.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    return null;
  }

  /// Can legitimately take a while on a cache-miss (the backend may run a
  /// live web search) — give it noticeably more rope than other calls
  /// before giving up, rather than the default client timeout.
  Future<ProductAiSummary?> getProductAiSummary(String token, String productId) async {
    try {
      final response = await http
          .get(_uri('/products/$productId/ai-summary/'), headers: _headers(token))
          .timeout(const Duration(seconds: 90));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ProductAiSummary.fromJson(_decode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {
      // Timeout or network error — caller shows a retry affordance.
    }
    return null;
  }

  /// Manual refresh button on either AI Summary card. `target` is
  /// 'community' or 'internet' — same generous timeout as the GET above,
  /// since this always makes a live OpenAI call (never cache-only).
  Future<ProductAiSummary?> refreshProductAiSummary(
    String token,
    String productId,
    String target,
  ) async {
    try {
      final response = await http
          .post(
            _uri('/products/$productId/ai-summary/refresh/'),
            headers: _headers(token, json: true),
            body: jsonEncode({'target': target}),
          )
          .timeout(const Duration(seconds: 90));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return ProductAiSummary.fromJson(_decode(response.body) as Map<String, dynamic>);
      }
    } catch (_) {
      // Timeout or network error — caller keeps showing the previous summary.
    }
    return null;
  }

  Future<bool> deleteProduct(String token, String id) async {
    final response = await http.delete(
      _uri('/reviews/$id/'),
      headers: _headers(token),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  // -------------------- USERS: PROFILE, SEARCH, FOLLOW GRAPH --------------------

  Future<PublicUser?> getUserProfile(String token, int userId) async {
    final response = await http.get(
      _uri('/users/$userId/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return PublicUser.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    return null;
  }

  Future<List<PublicUser>> searchUsers(String token, String query,
      {int pageNumber = 0, int pageSize = 20}) async {
    final response = await http.get(
      _uri('/users/search/', {
        'q': query,
        'page_number': pageNumber,
        'page_size': pageSize,
      }),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<PublicUser>> getFollowers(String token, int userId) async {
    final response = await http.get(
      _uri('/users/$userId/followers/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<PublicUser>> getFollowing(String token, int userId) async {
    final response = await http.get(
      _uri('/users/$userId/following/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Returns the resulting follow status ('accepted', 'pending') or null on failure.
  Future<String?> followUser(String token, int userId) async {
    final response = await http.post(
      _uri('/users/$userId/follow/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return body['follow_status']?.toString();
    }
    _captureError(response);
    return null;
  }

  Future<bool> unfollowUser(String token, int userId) async {
    final response = await http.delete(
      _uri('/users/$userId/follow/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<List<PublicUser>> getSuggestedUsers(String token, {int limit = 10}) async {
    final response = await http.get(
      _uri('/users/suggestions/', {'limit': limit}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  /// Sends the on-device-hashed contact set (never raw phone numbers) and
  /// returns people already on CircleFinds who matched.
  Future<List<PublicUser>> syncContacts(String token, List<String> hashes) async {
    final response = await http.post(
      _uri('/users/sync-contacts/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'hashes': hashes}),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['users'] ?? []) as List<dynamic>)
          .map((e) => PublicUser.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    _captureError(response);
    return [];
  }

  Future<bool> clearSyncedContacts(String token) async {
    final response = await http.delete(
      _uri('/users/sync-contacts/'),
      headers: _headers(token),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  Future<List<FollowRequest>> getFollowRequests(String token) async {
    final response = await http.get(
      _uri('/follow-requests/'),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return ((body['requests'] ?? []) as List<dynamic>)
          .map((e) => FollowRequest.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<bool> respondToFollowRequest(String token, int followerId, bool accept) async {
    final response = await http.post(
      _uri('/follow-requests/$followerId/respond/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'accept': accept}),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return true;
    }
    _captureError(response);
    return false;
  }

  Future<({List<NotificationItem> items, bool hasMore})> getNotifications(
    String token, {
    int pageNumber = 0,
    int pageSize = 20,
  }) async {
    final response = await http.get(
      _uri('/notifications/', {'page_number': pageNumber, 'page_size': pageSize, 'v': 2}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      final items = ((body['notifications'] ?? []) as List<dynamic>)
          .map((e) => NotificationItem.fromJson(e as Map<String, dynamic>))
          .toList();
      final control = body['control_data'] as Map<String, dynamic>?;
      final maxPage = (control?['max_page'] as num?)?.toInt() ?? 0;
      final currentPage = (control?['current_page'] as num?)?.toInt() ?? pageNumber;
      return (items: items, hasMore: currentPage + 1 < maxPage);
    }
    return (items: <NotificationItem>[], hasMore: false);
  }

  Future<int> getUnreadNotificationCount(String token) async {
    final response = await http.get(
      _uri('/notifications/unread-count/', {'v': 2}),
      headers: _headers(token),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body) as Map<String, dynamic>;
      return (body['count'] as num?)?.toInt() ?? 0;
    }
    return 0;
  }

  /// Fire-and-forget — the caller optimistically clears the local badge
  /// regardless of whether this round trip succeeds.
  Future<void> markNotificationsRead(String token) async {
    await http.post(
      _uri('/notifications/mark-read/'),
      headers: _headers(token, json: true),
    );
  }

  /// Registers this install's FCM token for pushes. Sent on every launch,
  /// which also keeps the backend's copy of the time zone current (quiet
  /// hours and the evening digest run on the user's local time).
  Future<bool> registerDevice(
    String token, {
    required String fcmToken,
    required String platform,
    required int utcOffsetMinutes,
  }) async {
    final response = await http.post(
      _uri('/devices/'),
      headers: _headers(token, json: true),
      body: jsonEncode({
        'token': fcmToken,
        'platform': platform,
        'utc_offset_minutes': utcOffsetMinutes,
      }),
    );
    return response.statusCode >= 200 && response.statusCode < 300;
  }

  Future<void> unregisterDevice(String token, String fcmToken) async {
    await http.delete(
      _uri('/devices/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'token': fcmToken}),
    );
  }

  Future<NotificationPreferences?> getNotificationPreferences(String token) async {
    final response = await http.get(_uri('/notifications/settings/'), headers: _headers(token));
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return NotificationPreferences.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    return null;
  }

  /// Saves the given switches; returns the server's full copy afterwards.
  Future<NotificationPreferences?> updateNotificationPreferences(
    String token,
    Map<String, bool> changes,
  ) async {
    final response = await http.put(
      _uri('/notifications/settings/'),
      headers: _headers(token, json: true),
      body: jsonEncode(changes),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return NotificationPreferences.fromJson(_decode(response.body) as Map<String, dynamic>);
    }
    _captureError(response);
    return null;
  }

  /// Fire-and-forget: tells the backend a push was tapped (an opened digest
  /// keeps the digest on its daily schedule).
  Future<void> reportPushOpened(String token, int logId) async {
    await http.post(
      _uri('/notifications/push-opened/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'log_id': logId}),
    );
  }

  Future<Map<String, dynamic>?> registerUser({
    required String token,
    required Map<String, String> fields,
    XFile? profilePhoto,
  }) => _multipartRequest(
        token: token,
        path: '/user/register/',
        method: 'POST',
        fields: fields,
        fileField: 'profile_photo',
        file: profilePhoto,
      );

  Future<Map<String, dynamic>?> updateUser({
    required String token,
    required Map<String, String> fields,
    XFile? profilePhoto,
  }) => _multipartRequest(
        token: token,
        path: '/self/',
        method: 'PUT',
        fields: fields,
        fileField: 'profile_photo',
        file: profilePhoto,
      );

  /// Updates just the rating/review text of an existing review — product
  /// fields aren't editable here since they're shared across other users'
  /// reviews of the same product.
  Future<Map<String, dynamic>?> editReview({
    required String token,
    required String reviewId,
    required double rating,
    required String reviewText,
  }) async {
    final response = await http.put(
      _uri('/reviews/$reviewId/'),
      headers: _headers(token, json: true),
      body: jsonEncode({'rating': rating, 'review_text': reviewText}),
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      return _decode(response.body) as Map<String, dynamic>;
    }
    _captureError(response);
    return null;
  }

  void _captureError(http.Response response) {
    try {
      final decoded = _decode(response.body);
      if (decoded is Map<String, dynamic>) {
        if (decoded['errors'] is Map<String, dynamic>) {
          final errors = decoded['errors'] as Map<String, dynamic>;
          lastErrorMessage = errors.entries
              .map((entry) => '${entry.key}: ${entry.value}')
              .join('\n');
          return;
        }
        if (decoded['error'] != null) {
          lastErrorMessage = decoded['error'].toString();
          return;
        }
        if (decoded['message'] != null) {
          lastErrorMessage = decoded['message'].toString();
          return;
        }
      }
      lastErrorMessage = 'Request failed (${response.statusCode}).';
    } catch (_) {
      lastErrorMessage = response.body.isNotEmpty
          ? response.body
          : 'Request failed (${response.statusCode}).';
    }
  }

  Future<Map<String, dynamic>?> _multipartRequest({
    required String token,
    required String path,
    required String method,
    required Map<String, String> fields,
    required String fileField,
    XFile? file,
  }) async {
    final request = http.MultipartRequest(method, _uri(path));
    request.headers.addAll(_headers(token));
    request.fields.addAll(fields);

    if (file != null) {
      final bytes = await file.readAsBytes();
      request.files.add(
        http.MultipartFile.fromBytes(
          fileField,
          bytes,
          filename: file.name,
        ),
      );
    }

    final streamed = await request.send();
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      lastErrorMessage = '';
      try {
        return _decode(response.body) as Map<String, dynamic>;
      } catch (_) {
        return {'message': response.body};
      }
    }
    _captureError(response);
    return null;
  }
}
