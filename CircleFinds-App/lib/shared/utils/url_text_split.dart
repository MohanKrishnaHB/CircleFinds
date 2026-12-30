/// The first http(s) URL found in [text], if any, and whatever text is left
/// once that URL is removed — lets a pasted "check this out
/// https://amazon.com/x" search the link itself first and fall back to the
/// leftover words if that link doesn't resolve to anything, rather than
/// searching the literal whole string (link included) as one blob.
class UrlTextSplit {
  const UrlTextSplit({this.url, required this.remainingText});

  final String? url;
  final String remainingText;

  bool get hasUrl => url != null;

  static final _urlPattern = RegExp(r'https?://\S+', caseSensitive: false);

  factory UrlTextSplit.from(String text) {
    final match = _urlPattern.firstMatch(text);
    if (match == null) return UrlTextSplit(remainingText: text.trim());
    final remaining = (text.substring(0, match.start) + text.substring(match.end)).trim();
    return UrlTextSplit(url: match.group(0), remainingText: remaining);
  }
}
