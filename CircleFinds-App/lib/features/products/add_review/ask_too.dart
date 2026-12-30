import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/models/seek_item.dart';
import '../../../core/services/push_service.dart';
import '../../../core/state/session_controller.dart';
import '../../../shared/utils/fade_through.dart';
import '../../../shared/utils/toast.dart';
import '../product_detail_page.dart';
import 'askable_products.dart';

/// Friends' asks shown with an "I'm asking too" button: one tap asks your
/// own friends for the same product (a second tap takes it back) — or, for
/// a plain text ask, the same words. Shared by the Ask Review page and the
/// full list of friends' asks it links to.
mixin AskToo<T extends StatefulWidget> on State<T> {
  // Seeks you're asking about too (by seek id), and ones mid-request.
  final Set<int> _askingToo = {};
  final Set<int> _askTooBusy = {};

  /// Passed on to the product page (drops Add Review from its footer
  /// during the onboarding step).
  bool get askTooOnboarding => false;

  /// Called whenever you start asking, here or on the product's page.
  void onAskedToo() {}

  /// Tapping a plain text ask, which has no product page to open.
  void onTextSeekTap(SeekItem seek);

  /// Picks up which of freshly loaded [seeks] you're already asking about.
  void noteAskingToo(Iterable<SeekItem> seeks) =>
      _askingToo.addAll(seeks.where((seek) => seek.viewerAsked).map((seek) => seek.id));

  bool isAskingToo(SeekItem seek) => _askingToo.contains(seek.id);

  String askTooLabel(SeekItem seek) => isAskingToo(seek) ? 'Asking too ✓' : "I'm asking too";

  void _setAskingToo(SeekItem seek, bool asking) {
    setState(() => asking ? _askingToo.add(seek.id) : _askingToo.remove(seek.id));
    if (asking) onAskedToo();
  }

  Future<void> askToo(SeekItem seek) async {
    if (_askTooBusy.contains(seek.id)) return;
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    final productId = seek.matchedProductId;
    if (productId == null && isAskingToo(seek)) {
      messenger.showToast("You're already asking for this");
      return;
    }
    setState(() => _askTooBusy.add(seek.id));
    final bool asking;
    if (productId != null) {
      asking = await session.apiService.toggleProductAsk(session.token, productId);
    } else {
      asking = await session.apiService.createSeekRequest(session.token, seek.queryText) != null;
    }
    if (!mounted) return;
    setState(() => _askTooBusy.remove(seek.id));
    if (productId == null && !asking) {
      messenger.showErrorToast('Could not save your request. Try again.');
      return;
    }
    _setAskingToo(seek, asking);
    messenger.showToast(asking ? 'Asked your friend circle for reviews' : 'Removed your ask');
    if (asking) await PushService.instance.offerAfterAsk(context);
  }

  /// The product's page, Ask Review first — or [onTextSeekTap] for a plain
  /// text ask.
  void openAskTooSeek(SeekItem seek) {
    final productId = seek.matchedProductId;
    if (productId == null) {
      onTextSeekTap(seek);
      return;
    }
    Navigator.push(
      context,
      FadeThroughRoute(
        builder: (context) => ProductDetailPage(
          product: askableProductItem(
            productId,
            seek.matchedProductTitle ?? seek.queryText,
            seek.matchedProductPhoto ?? '',
            seek.matchedProductLink ?? '',
          ),
          onboarding: askTooOnboarding,
          onAskedChanged: (asked) {
            if (mounted) _setAskingToo(seek, asked);
          },
        ),
      ),
    );
  }
}
