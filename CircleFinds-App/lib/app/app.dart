import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../features/auth/follow_suggestions_page.dart';
import '../features/auth/intro_consent_page.dart';
import '../features/auth/register_page.dart';
import '../features/home/app_shell.dart';
import '../features/products/add_review/add_review_entry_page.dart';
import '../features/products/add_review/seek_review_page.dart';
import '../features/update/update_required_page.dart';
import '../core/state/session_controller.dart';
import '../core/state/theme_controller.dart';
import '../shared/utils/toast.dart';
import 'theme/app_theme.dart';

class CircleFindsApp extends StatelessWidget {
  const CircleFindsApp({super.key, SessionController? session})
    : _session = session;

  // Accepts an externally-owned SessionController (main.dart creates one so
  // ShareIntentService can read auth state without reaching into the widget
  // tree) while still defaulting to owning its own for existing call sites.
  final SessionController? _session;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => _session ?? (SessionController()..initialize()),
      child: Consumer<SessionController>(
        builder: (context, session, _) {
          final home = _buildHome(session);
          return ListenableBuilder(
            listenable: ThemeController.instance,
            builder: (context, _) => MaterialApp(
              navigatorKey: rootNavigatorKey,
              debugShowCheckedModeBanner: false,
              title: 'CircleFinds',
              // AppTheme.theme already follows the Light / Dark / System
              // choice (see ThemeController), so there's only ever one theme.
              theme: AppTheme.theme,
              themeMode: ThemeMode.light,
              // Cross-fades between root stages (loading → login → onboarding
              // steps → AppShell) instead of hard-swapping. Keyed by page type,
              // so rebuilds within the same stage don't re-trigger the fade.
              home: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.passthrough,
                  children: [...previous, ?current],
                ),
                child: KeyedSubtree(
                  key: ValueKey(home.runtimeType),
                  child: home,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHome(SessionController session) {
    // Never actually shown: the first frame waits for the session (see
    // main), so the native launch screen covers this whole phase.
    if (session.isInitializing) {
      return const SizedBox.shrink();
    }
    // Checked first and unconditionally — ahead of auth state — so a build
    // below the backend's minimum is blocked whether the user is logged in
    // or not.
    if (session.updateRequired) {
      return UpdateRequiredPage(storeUrl: session.updateStoreUrl);
    }
    if (session.isAuthenticated && session.needsRegistration) {
      return const RegisterPage();
    }
    if (session.isAuthenticated && session.user != null) {
      final step = onboardingStepFor(session);
      if (step != null) return step;
      session.markOnboardingComplete();
      return AppShell(key: AppShell.shellKey);
    }
    // Logged out: the intro once, then the guest version of the app.
    if (!session.introSeen) {
      return IntroConsentPage(
        onContinue: () => session.markIntroSeen(),
        onLogin: () => session.markIntroSeen(openLogin: true),
      );
    }
    return AppShell(key: AppShell.shellKey);
  }
}

/// The onboarding step a signed-in user still has to clear, or null once
/// they're done. Shared by the root gate and the login sheet (which signs
/// people in without going back through the gate).
Widget? onboardingStepFor(SessionController session) {
  final user = session.user;
  if (user == null) return null;
  // hasCompletedOnboarding is a one-way, backend-persisted flag — once
  // set, these steps are never shown again regardless of what the live
  // counts below say later (e.g. unfollowing everyone or deleting your
  // only review shouldn't force a genuinely-onboarded user back through
  // onboarding on a future launch). Only while it's still false do we
  // derive onboarding stage from real counts, so killing the app
  // mid-onboarding and relaunching correctly resumes at whichever step
  // is still unmet rather than dropping straight into AppShell.
  if (user.hasCompletedOnboarding) return null;
  // Uses followingOrRequestedCount (not followingCount) so a sent-but-
  // still-pending request to a private account counts too — accepting
  // it is out of the new user's control.
  if (user.followingOrRequestedCount <
      session.remoteConfig.minFollowsToContinueOnboarding) {
    return const FollowSuggestionsPage();
  }
  if (user.reviewsCount < 1) {
    return const AddReviewEntryPage(onboarding: true);
  }
  if (user.asksCount < 1) {
    return const SeekReviewPage(onboarding: true);
  }
  return null;
}
