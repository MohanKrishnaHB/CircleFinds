/// Result of `/app-version/` — the lowest build number still allowed to
/// run, per platform, plus where to send the user to update. Fetched
/// before auth even initializes, so this must tolerate being offline: see
/// `AppVersionRequirement.fallback`.
class AppVersionRequirement {
  const AppVersionRequirement({
    required this.minSupportedBuildIos,
    required this.minSupportedBuildAndroid,
    required this.appStoreUrl,
    required this.playStoreUrl,
  });

  final int minSupportedBuildIos;
  final int minSupportedBuildAndroid;
  final String appStoreUrl;
  final String playStoreUrl;

  /// Used when the check fails (offline, backend down) or hasn't run yet.
  /// Thresholds of 0 mean "nothing is blocked" — a network hiccup must
  /// never lock everyone out of the app.
  static const fallback = AppVersionRequirement(
    minSupportedBuildIos: 0,
    minSupportedBuildAndroid: 0,
    appStoreUrl: 'https://apps.apple.com/in/app/circlefinds/id6759216044',
    playStoreUrl:
        'https://play.google.com/store/apps/details?id=com.circlefinds.com.app&hl=en_IN',
  );

  factory AppVersionRequirement.fromJson(Map<String, dynamic> json) => AppVersionRequirement(
        minSupportedBuildIos: (json['min_supported_build_ios'] as num?)?.toInt() ?? 0,
        minSupportedBuildAndroid: (json['min_supported_build_android'] as num?)?.toInt() ?? 0,
        appStoreUrl: (json['appstore_url'] as String?) ?? fallback.appStoreUrl,
        playStoreUrl: (json['playstore_url'] as String?) ?? fallback.playStoreUrl,
      );
}
