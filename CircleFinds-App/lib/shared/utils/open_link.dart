import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens a product/store link outside the app: in the store's own app
/// (Amazon, Flipkart, …) when it's installed and claims the link, else in
/// the phone's browser — never the in-app browser, which is where a plain
/// [launchUrl] lands on iOS.
Future<void> openExternalLink(String link) async {
  final uri = Uri.tryParse(link.trim());
  if (uri == null) return;
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)) return;
  } on PlatformException {
    // No app claims the link: fall through to the browser.
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
