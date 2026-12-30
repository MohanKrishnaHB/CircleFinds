import 'package:firebase_core/firebase_core.dart';

class AppConfig {
  static const brandName = 'CircleFinds';
  static const websiteUrl = 'https://circlefinds.com';

  /// Set to true to hit the Django server on this Mac from a physical device.
  static const useLocalBackend = false;
  static const localBackendHost = '192.168.29.5';
  static const localBackendPort = 8000;

  static const baseUrl = useLocalBackend && !bool.fromEnvironment('SCREENSHOT_MODE')
      ? 'http://$localBackendHost:$localBackendPort/api'
      : 'https://circlefinds.com/api';
  static const introConsentAcceptedKey = 'intro_consent_accepted';
  static const appOpenCountKey = 'app_open_count';
  static const themeModeKey = 'theme_mode';
  static const productTourSeenKey = 'product_tour_seen';
  static const addReviewSearchTipSeenKey = 'add_review_search_tip_seen';
  static const askReviewSearchTipSeenKey = 'ask_review_search_tip_seen';

  /// Product IDs whose AI summary a logged-out user has already seen —
  /// capped at [guestAiSummaryLimit] products (see GuestQuota).
  static const guestAiSummaryProductIdsKey = 'guest_ai_summary_product_ids';
  static const guestAiSummaryLimit = 3;

  /// Same, for the review preview on Product Detail.
  static const guestReviewProductIdsKey = 'guest_review_product_ids';
  static const guestReviewLimit = 3;

  static const iosFirebaseOptions = FirebaseOptions(
    apiKey: 'AIzaSyCYEktKcYAoa6dg0fe0pHdLQAs28qLi0F4',
    appId: '1:1017548264843:ios:ffa568bb2cc2d9252c0b8e',
    messagingSenderId: '1017548264843',
    projectId: 'circle-finds-x4rbcb',
    storageBucket: 'circle-finds-x4rbcb.firebasestorage.app',
    iosClientId:
        '1017548264843-2bfoe044tso7pglp1qbr7jd6v0afgbaq.apps.googleusercontent.com',
    iosBundleId: 'com.circlefinds.com.app',
  );

  static const webFirebaseOptions = FirebaseOptions(
    apiKey: 'AIzaSyAx8PjquiGS-5MecT4aIBR-x3IXoZLaUWA',
    authDomain: 'circle-finds-x4rbcb.firebaseapp.com',
    projectId: 'circle-finds-x4rbcb',
    storageBucket: 'circle-finds-x4rbcb.firebasestorage.app',
    messagingSenderId: '1017548264843',
    appId: '1:1017548264843:web:058dd664609aea962c0b8e',
    measurementId: 'G-H99HFTD3RJ',
  );
}
