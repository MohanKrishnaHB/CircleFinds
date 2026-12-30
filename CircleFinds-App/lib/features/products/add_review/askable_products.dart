import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/product_item.dart';
import '../../../core/models/product_suggestion.dart';
import '../../../core/services/push_service.dart';
import '../../../core/state/session_controller.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/utils/toast.dart';
import '../../../shared/widgets/product_suggestion_card.dart';
import '../product_detail_page.dart';

/// A catalog product to open on its page, which only needs these fields.
ProductItem askableProductItem(int id, String title, String photo, String link) => ProductItem(
      id: '$id',
      productId: '$id',
      title: title,
      link: link,
      photo: photo,
      rating: 0,
      review: '',
      ownerId: 0,
      ownerUserName: '',
      profileLink: '',
    );

/// Store search results (Amazon / Flipkart) you can ask your friends to
/// review: each card opens the product's page in Ask Review mode, and its
/// "Ask" button toggles the ask in place. Shared by the Ask Review page and
/// Search's "didn't find it" results. A store result isn't in the catalog
/// yet, so it's saved there first (once) — the card shows busy meanwhile.
mixin AskableProducts<T extends StatefulWidget> on State<T> {
  final Set<String> _busyKeys = {};
  final Set<String> _askedKeys = {};
  final Map<String, int> _resolvedIds = {};

  static const gridDelegate = SliverGridDelegateWithMaxCrossAxisExtent(
    maxCrossAxisExtent: 220,
    crossAxisSpacing: 12,
    mainAxisSpacing: 12,
    mainAxisExtent: 316,
  );

  /// Prefix for the cards' photo Hero tags, unique per page.
  String get askHeroScope;

  /// Passed on to the product page (drops Add Review from its footer
  /// during the onboarding step).
  bool get askOnboarding => false;

  /// Passed on to the product page: Search offers to ask about a product
  /// nobody has reviewed yet.
  bool get promptAskIfNoReviews => false;

  /// Called whenever an ask is placed, here or on the product's page.
  void onProductAsked() {}

  String _keyFor(ProductSuggestion item) => item.id != null
      ? 'id:${item.id}'
      : 'ext:${item.source}:${item.externalId}:${item.title}';

  String _photoHeroTag(ProductSuggestion item) => '$askHeroScope/photo-${_keyFor(item)}';

  /// The product's CircleFinds id — saving a store search result to the
  /// catalog first if it isn't there yet (remembered, so it's done once).
  Future<int?> _resolveId(ProductSuggestion item) async {
    final key = _keyFor(item);
    final known = item.id ?? _resolvedIds[key];
    if (known != null) return known;
    final session = context.read<SessionController>();
    final productId = await session.apiService.resolveProduct(
      session.token,
      source: item.source,
      externalId: item.externalId,
      title: item.title,
      image: item.photo,
      link: item.link,
    );
    if (productId != null) _resolvedIds[key] = productId;
    return productId;
  }

  void _setAsked(String key, bool asked) {
    setState(() => asked ? _askedKeys.add(key) : _askedKeys.remove(key));
    if (asked) onProductAsked();
  }

  /// Opens the product's page right away — one not in the catalog yet is
  /// saved there by the page itself, behind its skeleton.
  void _onCardTap(ProductSuggestion item) {
    final key = _keyFor(item);
    if (_busyKeys.contains(key)) return;
    final productId = item.id ?? _resolvedIds[key];
    Navigator.push(
      context,
      FadeThroughRoute(
        builder: (context) => ProductDetailPage(
          product: askableProductItem(productId ?? 0, item.title, item.photo, item.link),
          resolveProduct: productId == null ? () => _resolveId(item) : null,
          promptAskIfNoReviews: promptAskIfNoReviews,
          openAddReviewForm: false,
          onboarding: askOnboarding,
          heroTag: _photoHeroTag(item),
          // Mirrors the Ask Review button over there as it's toggled, so
          // this card doesn't need a separate tap on its own "Ask" button
          // to catch up.
          onAskedChanged: (asked) {
            if (mounted) _setAsked(key, asked);
          },
        ),
      ),
    );
  }

  Future<void> _onAsk(ProductSuggestion item) async {
    final key = _keyFor(item);
    if (_busyKeys.contains(key)) return;
    setState(() => _busyKeys.add(key));

    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final productId = await _resolveId(item);

    if (!mounted) return;
    if (productId == null) {
      setState(() => _busyKeys.remove(key));
      messenger.showErrorToast('Could not save this ask. Try again.');
      return;
    }

    final asked = await session.apiService.toggleProductAsk(session.token, productId);
    if (!mounted) return;
    setState(() => _busyKeys.remove(key));
    _setAsked(key, asked);
    messenger.showToast(asked ? 'Asked your friend circle for reviews' : 'Removed your ask');
    if (asked) await PushService.instance.offerAfterAsk(context);
  }

  Widget askableProductCard(ProductSuggestion item) {
    final key = _keyFor(item);
    final asked = _askedKeys.contains(key);
    return ProductSuggestionCard(
      heroTag: _photoHeroTag(item),
      photo: item.photo,
      title: item.title,
      busy: _busyKeys.contains(key),
      seekingName: item.seekingName,
      seekingCount: item.seekingCount,
      onTap: () => _onCardTap(item),
      onAddReview: () => _onAsk(item),
      buttonLabel: asked ? 'Asked ✓' : 'Ask',
      actionCompleted: asked,
    );
  }
}
