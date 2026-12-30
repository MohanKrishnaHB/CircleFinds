import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';

/// Logged-out users can see some things for only a few different products:
/// [aiSummary] (the AI Summary tab) and [reviews] (the review preview).
/// Tracked on-device only — reinstalling resets it, which is accepted (the
/// public endpoints only serve stored data, so this can't run up costs).
/// Re-opening a product already counted is always free.
class GuestQuota {
  const GuestQuota._(this._key, this.limit);

  static const aiSummary =
      GuestQuota._(AppConfig.guestAiSummaryProductIdsKey, AppConfig.guestAiSummaryLimit);
  static const reviews =
      GuestQuota._(AppConfig.guestReviewProductIdsKey, AppConfig.guestReviewLimit);

  final String _key;
  final int limit;

  Future<List<String>> _viewedIds() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key) ?? [];
  }

  /// Whether [productId] may be shown, and how many of the free slots are
  /// used so far.
  Future<({bool allowed, int used})> check(String productId) async {
    final viewed = await _viewedIds();
    final allowed = viewed.contains(productId) || viewed.length < limit;
    return (allowed: allowed, used: viewed.length);
  }

  /// Counts [productId] against the limit (once); returns slots used.
  Future<int> record(String productId) async {
    final viewed = await _viewedIds();
    if (viewed.contains(productId)) return viewed.length;
    final updated = [...viewed, productId];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, updated);
    return updated.length;
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  /// Logging in lifts every limit; start fresh if they ever log out again.
  static Future<void> clearAll() async {
    await aiSummary.clear();
    await reviews.clear();
  }
}
