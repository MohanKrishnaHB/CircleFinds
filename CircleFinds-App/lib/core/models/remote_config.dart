/// App-wide tunable thresholds fetched from the backend (Django admin,
/// no deploy needed) — e.g. when the Home feed should auto-prompt for
/// contacts access.
class RemoteAppConfig {
  const RemoteAppConfig({
    required this.minAppOpensBeforeContactsPrompt,
    required this.minFollowingBeforeContactsPrompt,
    required this.minFollowsToContinueOnboarding,
    required this.minFollowingForHomeSuggestionsBelowFeed,
    required this.notificationPromptCooldownDays,
  });

  final int minAppOpensBeforeContactsPrompt;
  final int minFollowingBeforeContactsPrompt;

  /// Follow Suggestions onboarding step: how many people must be followed
  /// (or requested) before "Next" unlocks.
  final int minFollowsToContinueOnboarding;

  /// Home: below this many follows, "People you may know" sits at the very
  /// top of the feed; at/above it, it moves down past a few product rows.
  final int minFollowingForHomeSuggestionsBelowFeed;

  /// After the user says No to "get notified?" on an ask, don't ask again
  /// for this many days.
  final int notificationPromptCooldownDays;

  // Used if the fetch fails (offline, backend down) — same numbers as the
  // backend model's own defaults, so behavior degrades to "as if admin
  // never touched it" rather than "never prompt" or "always prompt".
  static const fallback = RemoteAppConfig(
    minAppOpensBeforeContactsPrompt: 3,
    minFollowingBeforeContactsPrompt: 5,
    minFollowsToContinueOnboarding: 2,
    minFollowingForHomeSuggestionsBelowFeed: 5,
    notificationPromptCooldownDays: 7,
  );

  factory RemoteAppConfig.fromJson(Map<String, dynamic> json) => RemoteAppConfig(
        minAppOpensBeforeContactsPrompt:
            (json['min_app_opens_before_contacts_prompt'] as num?)?.toInt() ?? 3,
        minFollowingBeforeContactsPrompt:
            (json['min_following_before_contacts_prompt'] as num?)?.toInt() ?? 5,
        minFollowsToContinueOnboarding:
            (json['min_follows_to_continue_onboarding'] as num?)?.toInt() ?? 2,
        minFollowingForHomeSuggestionsBelowFeed:
            (json['min_following_for_home_suggestions_below_feed'] as num?)?.toInt() ?? 5,
        notificationPromptCooldownDays:
            (json['notification_prompt_cooldown_days'] as num?)?.toInt() ?? 7,
      );
}
