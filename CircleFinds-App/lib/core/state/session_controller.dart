import 'dart:io';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../models/app_version_requirement.dart';
import '../models/remote_config.dart';
import '../models/user_profile.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../services/push_service.dart';

class SessionController extends ChangeNotifier {
  final AuthService authService = AuthService();
  final ApiService apiService = ApiService();

  bool _isInitializing = true;
  bool _isBusy = false;
  bool _needsRegistration = false;
  String _token = '';
  UserProfile? _user;
  RemoteAppConfig _remoteConfig = RemoteAppConfig.fallback;
  bool _remoteConfigLoaded = false;
  bool _updateRequired = false;
  String _updateStoreUrl = AppVersionRequirement.fallback.appStoreUrl;
  bool _introSeen = false;
  bool _loginPromptRequested = false;

  // Called once app.dart's root gate determines all three onboarding steps
  // (follow/add review/ask review) are cleared. Flips the local flag
  // immediately (not persisted locally, but mutating in place rather than
  // via notifyListeners — this runs mid-build) so the gate never re-shows
  // onboarding again this session even before the server confirms, then
  // best-effort persists it server-side so a *future* cold start also skips
  // straight past onboarding instead of re-deriving its stage from live
  // counts that may have since dipped back to zero (e.g. deleting your only
  // review).
  void markOnboardingComplete() {
    final user = _user;
    if (user == null || user.hasCompletedOnboarding) return;
    user.hasCompletedOnboarding = true;
    apiService.completeOnboarding(_token);
  }

  bool get isInitializing => _isInitializing;
  bool get isBusy => _isBusy;
  bool get needsRegistration => _needsRegistration;
  bool get isAuthenticated => _token.isNotEmpty;

  /// Browsing without an account (or before registration finishes): screens
  /// show the limited guest version and route actions to the login sheet.
  bool get isGuest => _user == null;

  /// Whether the intro cards have been seen once — after that, a logged-out
  /// launch goes straight to the guest Home.
  bool get introSeen => _introSeen;
  String get token => _token;
  UserProfile? get user => _user;
  String get lastErrorMessage => apiService.lastErrorMessage;

  // Forced-update gate: true once we've confirmed this installed build is
  // below the backend's configured minimum for this platform. Checked
  // first, ahead of Firebase/auth, so it applies whether or not the user
  // is logged in.
  bool get updateRequired => _updateRequired;
  String get updateStoreUrl => _updateStoreUrl;

  Future<void> initialize() async {
    try {
      await _bumpAppOpenCount();
      await _loadIntroSeen();
      await _checkVersionGate();
      if (_updateRequired) return;
      await _loadSession();
    } catch (error, stackTrace) {
      debugPrint('SessionController.initialize failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _token = '';
      _user = null;
      _needsRegistration = false;
    } finally {
      _isInitializing = false;
      notifyListeners();
    }
  }

  Future<void> _loadSession() async {
    await authService.initializeFirebase();
    _token = await authService.currentToken() ?? '';
    if (_token.isNotEmpty) {
      final loaded = await loadCurrentUser();
      _needsRegistration = !loaded;
      // Must be ready before the first _buildHome() evaluation — the
      // onboarding gate (follow-suggestions threshold) reads `remoteConfig`
      // synchronously, not via getRemoteConfig(), so a resumed/relaunched
      // session can't fall back to a stale default here.
      await getRemoteConfig();
    }
  }

  /// Compares this installed build number against the backend's configured
  /// minimum for the current platform. Always assigns (not just sets true)
  /// so a recheck can lift the block if the backend requirement changed —
  /// but a failed check (offline, backend down) leaves the existing state
  /// untouched rather than flipping either way on a transient error.
  Future<void> _checkVersionGate() async {
    try {
      final requirement = await apiService.getAppVersionRequirement();
      final info = await PackageInfo.fromPlatform();
      final installedBuild = int.tryParse(info.buildNumber) ?? 0;

      final int minSupportedBuild;
      final String storeUrl;
      if (Platform.isIOS) {
        minSupportedBuild = requirement.minSupportedBuildIos;
        storeUrl = requirement.appStoreUrl;
      } else if (Platform.isAndroid) {
        minSupportedBuild = requirement.minSupportedBuildAndroid;
        storeUrl = requirement.playStoreUrl;
      } else {
        return;
      }

      _updateRequired = minSupportedBuild > 0 && installedBuild < minSupportedBuild;
      if (_updateRequired) _updateStoreUrl = storeUrl;
    } catch (error) {
      debugPrint('SessionController._checkVersionGate failed: $error');
    }
  }

  /// Pull-to-refresh on the Update Required screen — re-checks against the
  /// backend and, if the block has lifted (admin relaxed the threshold, or
  /// this really is the updated build now), resumes the normal session
  /// load that was skipped at launch.
  Future<void> recheckVersionGate() async {
    final wasBlocked = _updateRequired;
    await _checkVersionGate();
    if (wasBlocked && !_updateRequired) {
      try {
        await _loadSession();
      } catch (error, stackTrace) {
        debugPrint('SessionController.recheckVersionGate failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }
    notifyListeners();
  }

  Future<bool> setAuthenticatedToken(String token) async {
    _token = token;

    var loaded = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      loaded = await loadCurrentUser();
      if (loaded) break;

      await Future.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      final refreshedToken =
          await authService.currentToken(forceRefresh: true);
      if (refreshedToken != null && refreshedToken.isNotEmpty) {
        _token = refreshedToken;
      }
    }

    _needsRegistration = !loaded;
    notifyListeners();
    return loaded;
  }

  Future<void> _loadIntroSeen() async {
    final prefs = await SharedPreferences.getInstance();
    _introSeen = prefs.getBool(AppConfig.introConsentAcceptedKey) ?? false;
  }

  /// Called from the intro's last step. [openLogin] is set by "I already
  /// have an account", so the guest shell opens the login sheet on arrival.
  Future<void> markIntroSeen({bool openLogin = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(AppConfig.introConsentAcceptedKey, true);
    _introSeen = true;
    if (openLogin) requestLoginPrompt();
    notifyListeners();
  }

  /// Asks the next guest AppShell to open the login sheet when it mounts.
  void requestLoginPrompt() => _loginPromptRequested = true;

  /// True once (then resets) after [requestLoginPrompt].
  bool consumeLoginPromptRequest() {
    final requested = _loginPromptRequested;
    _loginPromptRequested = false;
    return requested;
  }

  /// On-device launch counter, bumped once per app process — used to gate
  /// how eagerly Home auto-prompts for contacts access (see
  /// home_page.dart's `_maybeAutoRequestContacts`), independent of any
  /// backend-tracked state.
  Future<void> _bumpAppOpenCount() async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getInt(AppConfig.appOpenCountKey) ?? 0;
    await prefs.setInt(AppConfig.appOpenCountKey, current + 1);
  }

  // Synchronous read of whatever's cached (fallback until a fetch actually
  // succeeds) — for call sites like app.dart's onboarding gate that can't
  // await, and would otherwise silently fall back to hardcoded defaults.
  RemoteAppConfig get remoteConfig => _remoteConfig;

  /// Eagerly fetched once authenticated (see `_loadSession`) and cached for
  /// the rest of this app session; also safe to call lazily (e.g. Home's
  /// contacts-prompt gating) since it no-ops once already loaded.
  Future<RemoteAppConfig> getRemoteConfig() async {
    if (_remoteConfigLoaded) return _remoteConfig;
    if (_token.isEmpty) return RemoteAppConfig.fallback;
    final fetched = await apiService.getAppConfig(_token);
    _remoteConfig = fetched;
    _remoteConfigLoaded = true;
    return fetched;
  }

  void applyAuthenticatedUser({
    required String token,
    required Map<String, dynamic> userJson,
  }) {
    _token = token;
    _user = UserProfile.fromJson(userJson);
    _needsRegistration = false;
    _isInitializing = false;
    notifyListeners();
  }

  /// Login-sheet sign-in for an existing account. Loads the remote config
  /// before notifying, so the root gate's onboarding check never runs
  /// against fallback defaults.
  Future<void> signInExistingUser({
    required String token,
    required Map<String, dynamic> userJson,
  }) async {
    _token = token;
    await getRemoteConfig();
    applyAuthenticatedUser(token: token, userJson: userJson);
  }

  void prepareRegistration(String token) {
    _token = token;
    _user = null;
    _needsRegistration = true;
    _isInitializing = false;
    notifyListeners();
  }

  /// Re-fetches the current user's profile — onboarding pages call this on
  /// mount (see FollowSuggestionsPage/SeekReviewPage) so their completion
  /// gating (followingOrRequestedCount/reviewsCount/asksCount) always
  /// reflects the real server state instead of a stale snapshot from
  /// whenever the session first loaded — the bug where going back to an
  /// earlier onboarding step after already completing it would still show
  /// it as incomplete. Notifies listeners either way so any widget
  /// watching (including app.dart's root gate) picks up the change.
  Future<bool> loadCurrentUser() async {
    final json = await apiService.getSelfUser(_token);
    if (json == null) {
      _user = null;
      notifyListeners();
      return false;
    }
    _user = UserProfile.fromJson(json);
    notifyListeners();
    return true;
  }

  Future<bool> registerUser({
    required Map<String, String> fields,
    dynamic profilePhoto,
  }) async {
    _isBusy = true;
    notifyListeners();
    final response = await apiService.registerUser(
      token: _token,
      fields: fields,
      profilePhoto: profilePhoto,
    );
    _isBusy = false;
    if (response != null) {
      await loadCurrentUser();
      _needsRegistration = false;
      notifyListeners();
      return true;
    }
    notifyListeners();
    return false;
  }

  Future<bool> updateUser({
    required Map<String, String> fields,
    dynamic profilePhoto,
  }) async {
    _isBusy = true;
    notifyListeners();
    final response = await apiService.updateUser(
      token: _token,
      fields: fields,
      profilePhoto: profilePhoto,
    );
    _isBusy = false;
    if (response != null) {
      await loadCurrentUser();
      notifyListeners();
      return true;
    }
    notifyListeners();
    return false;
  }

  Future<bool> deleteAccount() async {
    if (_token.isEmpty) return false;
    _isBusy = true;
    notifyListeners();

    final deleted = await apiService.deleteSelfUser(_token);
    _isBusy = false;

    if (deleted) {
      await signOut();
      return true;
    }

    notifyListeners();
    return false;
  }

  Future<void> signOut() async {
    await PushService.instance.unregister(_token);
    await authService.signOut();
    _token = '';
    _user = null;
    _needsRegistration = false;
    notifyListeners();
  }
}
