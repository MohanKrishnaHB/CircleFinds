import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// Shares [text] via the OS share sheet. `share_plus` requires
/// `sharePositionOrigin` — without it the native call throws
/// "sharePositionOrigin: argument must be set" and nothing appears (needed
/// to anchor the popover on iPad, but this version enforces it on iPhone
/// too). Derived from [context]'s own render box, so no per-button
/// GlobalKey/Builder plumbing is needed at each call site.
Future<void> shareText(BuildContext context, String text) {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box != null ? box.localToGlobal(Offset.zero) & box.size : null;
  return SharePlus.instance.share(
    ShareParams(text: text, sharePositionOrigin: origin),
  );
}
