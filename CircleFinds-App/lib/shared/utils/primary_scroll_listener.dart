import 'package:flutter/widgets.dart';

/// For pages that load more results as they're scrolled: listens on the
/// route's [PrimaryScrollController] instead of owning a private
/// [ScrollController], since iOS's tap-the-status-bar-to-scroll-to-top only
/// ever drives the primary one. Pass [scrollController] to the page's
/// scroll view and implement [onPrimaryScroll].
mixin PrimaryScrollListener<T extends StatefulWidget> on State<T> {
  ScrollController? _primaryScroll;

  ScrollController get scrollController => _primaryScroll!;

  /// Whether exactly one scroll view is attached — check before reading
  /// `scrollController.position`, which throws with more than one. That
  /// briefly happens while AppShell cross-fades between two tabs, since
  /// both tabs' lists share the route's primary controller.
  bool get hasSinglePrimaryScroll => _primaryScroll?.positions.length == 1;

  void onPrimaryScroll();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = PrimaryScrollController.of(context);
    if (identical(controller, _primaryScroll)) return;
    _primaryScroll?.removeListener(onPrimaryScroll);
    _primaryScroll = controller..addListener(onPrimaryScroll);
  }

  @override
  void dispose() {
    // Not ours to dispose — the route owns it.
    _primaryScroll?.removeListener(onPrimaryScroll);
    super.dispose();
  }
}
