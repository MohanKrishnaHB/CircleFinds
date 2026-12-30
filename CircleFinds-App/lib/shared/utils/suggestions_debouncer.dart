import 'dart:async';

/// Debounces a text-driven suggestions lookup and drops any response that's
/// been superseded by a newer keystroke — the same stale-result guard used
/// by this app's existing search/pagination calls (compare the in-flight
/// request's query against the latest one dispatched before applying it).
class SuggestionsDebouncer {
  Timer? _timer;
  String _lastQuery = '';

  void onTextChanged(
    String text, {
    required Future<List<String>> Function(String query) fetch,
    required void Function(List<String> suggestions) onResult,
  }) {
    _timer?.cancel();
    final query = text.trim();
    if (query.length < 2) {
      _lastQuery = '';
      onResult(const []);
      return;
    }
    _timer = Timer(const Duration(milliseconds: 300), () async {
      _lastQuery = query;
      final suggestions = await fetch(query);
      if (query != _lastQuery) return;
      onResult(suggestions);
    });
  }

  void cancel() => _timer?.cancel();
}
