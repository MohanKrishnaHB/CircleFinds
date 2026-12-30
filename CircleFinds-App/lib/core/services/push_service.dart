import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:shared_preferences/shared_preferences.dart';

import '../state/session_controller.dart';

/// Push notifications: the permission ask, this device's FCM token, and
/// taps on pushes. Which pushes go out, and when, is decided entirely by the
/// backend (core/push.py) — the app only registers and routes.
///
/// Permission is never asked on launch or during onboarding. The first ask
/// comes right after the user asks for a review ([offerAfterAsk]), when
/// the value is obvious; Profile > Permissions can turn it on any time.
class PushService {
  PushService._();

  static final PushService instance = PushService._();

  static const String rationaleMessage =
      "We'll send notifications for reviews added by your friends, or when "
      'your friends ask for reviews.';

  static const _declinedAtKey = 'push_prompt_declined_at';

  SessionController? _session;
  void Function(Map<String, dynamic> data)? _onOpen;
  Map<String, dynamic>? _pendingOpen;
  String? _registeredToken;
  int? _registeredUserId;

  /// Bumped when a push arrives while the app is open. The OS doesn't show
  /// it then (the user is already here), so screens with a badge listen to
  /// this and refresh instead.
  final ValueNotifier<int> foregroundPushes = ValueNotifier(0);

  /// Wires up listeners. [onOpen] navigates for a tapped push; it's only
  /// called once a signed-in user is in the app (see [flushPendingOpen]).
  Future<void> initialize(
    SessionController session, {
    required void Function(Map<String, dynamic> data) onOpen,
  }) async {
    _session = session;
    _onOpen = onOpen;
    session.addListener(_onSessionChanged);
    try {
      final messaging = FirebaseMessaging.instance;
      messaging.onTokenRefresh.listen((_) => _register(force: true));
      FirebaseMessaging.onMessage.listen((_) => foregroundPushes.value++);
      FirebaseMessaging.onMessageOpenedApp.listen((message) => _open(message.data));
      final initial = await messaging.getInitialMessage();
      if (initial != null) _pendingOpen = initial.data;
    } catch (error) {
      debugPrint('PushService.initialize failed: $error');
    }
  }

  void _onSessionChanged() {
    final user = _session?.user;
    if (user != null && user.id != _registeredUserId) registerIfAllowed();
  }

  /// Sends this device's token to the backend if notifications are allowed.
  /// Safe to call any time; does nothing for guests or without permission.
  Future<void> registerIfAllowed() => _register();

  Future<void> _register({bool force = false}) async {
    final session = _session;
    final user = session?.user;
    if (session == null || user == null) return;
    if (!force && user.id == _registeredUserId) return;
    try {
      if (!(await ph.Permission.notification.status).isGranted) return;
      final messaging = FirebaseMessaging.instance;
      if (Platform.isIOS) {
        // Already granted, so no prompt — this just makes sure iOS has
        // registered for remote notifications before asking for a token.
        await messaging.requestPermission();
        for (var i = 0; i < 5 && await messaging.getAPNSToken() == null; i++) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      final token = await messaging.getToken();
      if (token == null) return;
      final ok = await session.apiService.registerDevice(
        session.token,
        fcmToken: token,
        platform: Platform.isIOS ? 'ios' : 'android',
        utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
      );
      if (ok) {
        _registeredToken = token;
        _registeredUserId = user.id;
      }
    } catch (error) {
      debugPrint('Push registration failed: $error');
    }
  }

  /// On logout: stop pushes to this device for the account signing out.
  /// Must run while the session token is still valid.
  Future<void> unregister(String sessionToken) async {
    final token = _registeredToken;
    _registeredToken = null;
    _registeredUserId = null;
    if (token == null || sessionToken.isEmpty) return;
    try {
      await _session?.apiService.unregisterDevice(sessionToken, token);
    } catch (error) {
      debugPrint('Push unregister failed: $error');
    }
  }

  Future<ph.PermissionStatus> status() => ph.Permission.notification.status;

  /// Right after the user asks for a review: "Get notified when friends
  /// review this?" Yes leads to the OS prompt. Skipped during onboarding,
  /// once permission is decided at the OS level, and for a while after the
  /// user says No (`notificationPromptCooldownDays`, set by admin).
  Future<void> offerAfterAsk(BuildContext context) async {
    final session = _session;
    final user = session?.user;
    if (session == null || user == null || !user.hasCompletedOnboarding) return;

    final current = await status();
    if (current.isGranted) {
      unawaited(registerIfAllowed());
      return;
    }
    if (current.isPermanentlyDenied || current.isRestricted) return;

    final prefs = await SharedPreferences.getInstance();
    final declinedAt = prefs.getInt(_declinedAtKey);
    final cooldown = Duration(days: session.remoteConfig.notificationPromptCooldownDays);
    if (declinedAt != null &&
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(declinedAt)) < cooldown) {
      return;
    }
    if (!context.mounted) return;

    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Get notified when friends review this?'),
        content: const Text(rationaleMessage),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('No')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Yes')),
        ],
      ),
    );
    if (yes != true) {
      await prefs.setInt(_declinedAtKey, DateTime.now().millisecondsSinceEpoch);
      return;
    }
    final result = await ph.Permission.notification.request();
    if (result.isGranted) {
      await prefs.remove(_declinedAtKey);
      await _register(force: true);
    } else {
      await prefs.setInt(_declinedAtKey, DateTime.now().millisecondsSinceEpoch);
    }
  }

  /// Profile > Permissions' "Allow": the OS prompt if it can still be shown,
  /// otherwise a pointer to Settings. Returns whether notifications are
  /// allowed afterwards.
  Future<bool> requestFromSettings(BuildContext context) async {
    final current = await status();
    if (current.isGranted) return true;
    if (current.isPermanentlyDenied || current.isRestricted) {
      if (context.mounted) await _showSettingsDialog(context);
      return false;
    }
    final result = await ph.Permission.notification.request();
    if (result.isGranted) {
      await _register(force: true);
      return true;
    }
    return false;
  }

  Future<void> _showSettingsDialog(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Notifications are off'),
        content: const Text(
          "You've turned off notifications for CircleFinds. Go to Settings to "
          'allow them, then come back.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              ph.openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  void _open(Map<String, dynamic> data) {
    _pendingOpen = data;
    flushPendingOpen();
  }

  /// Routes a tapped push once there's a signed-in user to show it to.
  /// AppShell calls this after its first frame, for a push that launched
  /// the app.
  void flushPendingOpen() {
    final data = _pendingOpen;
    final session = _session;
    if (data == null || session == null || session.user == null) return;
    _pendingOpen = null;
    final logId = int.tryParse('${data['log_id'] ?? ''}');
    if (logId != null) unawaited(session.apiService.reportPushOpened(session.token, logId));
    _onOpen?.call(data);
  }
}
