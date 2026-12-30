import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'app/app.dart';
import 'core/config/screenshot_mode.dart';
import 'core/services/push_service.dart';
import 'core/services/share_intent_service.dart';
import 'core/state/session_controller.dart';
import 'core/state/theme_controller.dart';
import 'features/notifications/push_navigation.dart';
import 'firebase_options.dart';

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // Nothing is drawn until the session has loaded, so the native launch
  // screen (logo and tagline) stays up for the whole startup — there's no
  // separate in-app loading screen after it.
  binding.deferFirstFrame();

  if (Firebase.apps.isEmpty) {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    } catch (error, stackTrace) {
      debugPrint('Firebase init with options failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      try {
        await Firebase.initializeApp();
      } catch (fallbackError, fallbackStackTrace) {
        debugPrint('Firebase fallback init failed: $fallbackError');
        debugPrintStack(stackTrace: fallbackStackTrace);
      }
    }
  }

  // Created here (rather than left for CircleFindsApp to own internally) so
  // ShareIntentService can read auth state to gate on, matching app.dart's
  // own auth-gate logic, without reaching into the widget tree.
  await ThemeController.load();
  await ScreenshotMode.load();

  final session = SessionController();
  void showFirstFrame() {
    if (session.isInitializing) return;
    session.removeListener(showFirstFrame);
    binding.allowFirstFrame();
  }
  session.addListener(showFirstFrame);
  session.initialize();
  unawaited(ShareIntentService(session).initialize());
  unawaited(PushService.instance.initialize(session, onOpen: openPushTarget));

  runApp(CircleFindsApp(session: session));
}
