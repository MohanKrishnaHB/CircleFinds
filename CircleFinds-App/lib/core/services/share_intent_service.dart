import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../../features/home/app_shell.dart';
import '../state/session_controller.dart';

/// Bridges the OS share sheet (e.g. sharing an Amazon product page's link
/// into this app) into the existing Add Review search flow via
/// [AppShell.openAddReview]. Amazon's share sheet — like virtually every
/// app's — only ever shares plain text/links, never an attached image, so an
/// image/video/file share is deliberately ignored here: routing one
/// anywhere would need a backend image-upload endpoint that doesn't exist
/// yet and is out of scope for this pass.
///
/// iOS and Android take genuinely different paths here. Android's SEND
/// intent reaches this app's Activity directly, so the receive_sharing_intent
/// plugin's own stream works as documented. iOS Share Extensions run in a
/// separate process and — per Apple's own extension-point documentation —
/// are not allowed to ask the system to reopen their containing app (that's
/// restricted to Today widgets only); the classic responder-chain workaround
/// other plugins rely on turned out unreliable on this device's iOS version.
/// So on iOS, `ios/Share Extension/ShareViewController.swift` just saves the
/// shared link to the App Group and closes, and `ios/Runner/AppDelegate.swift`
/// exposes a `circlefinds/share_intent` channel this class polls — once at
/// startup and again on every foreground resume — since there's no "a share
/// arrived" event to listen for instead.
class ShareIntentService with WidgetsBindingObserver {
  ShareIntentService(this._session);

  final SessionController _session;

  static final RegExp _urlPattern = RegExp(r'https?://\S+');
  static const _iosChannel = MethodChannel('circlefinds/share_intent');

  StreamSubscription<List<SharedMediaFile>>? _androidStreamSub;
  String? _lastHandledText;

  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);

    if (Platform.isIOS) {
      await _checkIOSPendingShare();
      return;
    }

    final initialMedia = await ReceiveSharingIntent.instance.getInitialMedia();
    await _handle(_extractSharedText(initialMedia));
    // Always reset after a cold-start check, even if nothing usable was
    // found (image-only share, or dropped for being logged out) — otherwise
    // the same stale intent gets redelivered by getInitialMedia() later.
    unawaited(ReceiveSharingIntent.instance.reset());

    _androidStreamSub = ReceiveSharingIntent.instance.getMediaStream().listen(
      (files) async {
        await _handle(_extractSharedText(files));
        unawaited(ReceiveSharingIntent.instance.reset());
      },
      onError: (Object error) => debugPrint('ShareIntentService stream error: $error'),
    );
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _androidStreamSub?.cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isIOS && state == AppLifecycleState.resumed) {
      unawaited(_checkIOSPendingShare());
    }
  }

  Future<void> _checkIOSPendingShare() async {
    Map<Object?, Object?>? result;
    try {
      result = await _iosChannel.invokeMapMethod<Object?, Object?>('getPendingShare');
    } on PlatformException catch (error) {
      debugPrint('ShareIntentService iOS channel error: $error');
      return;
    }
    final path = result?['path'] as String?;
    await _handle(path);
  }

  Future<void> _handle(String? rawText) async {
    if (rawText == null || rawText.isEmpty) return;
    // Guards against redelivery (e.g. Android's stream firing twice for the
    // same intent on a singleTask activity resume).
    if (rawText == _lastHandledText) return;

    final shellState = await _waitForShell();
    if (shellState == null) return;

    _lastHandledText = rawText;
    final urlMatch = _urlPattern.firstMatch(rawText);
    shellState.openAddReview(initialQuery: urlMatch?.group(0) ?? rawText);
  }

  /// Only a text or url share carries a usable string (in [SharedMediaFile.path]
  /// per the package's own encoding); an image/video/file share has nothing to
  /// route, and is ignored rather than routed anywhere. Android only.
  String? _extractSharedText(List<SharedMediaFile> files) {
    for (final file in files) {
      if (file.type == SharedMediaType.text || file.type == SharedMediaType.url) {
        final text = file.path.trim();
        if (text.isNotEmpty) return text;
      }
    }
    return null;
  }

  /// A cold-start share arrives before `SessionController.initialize()` and
  /// `AppShell`'s first build necessarily finish, so poll briefly for both
  /// rather than dropping a share that would resolve fine a moment later. On
  /// a resume check the app is already fully up, so this returns on the
  /// first iteration. A guest's shell takes it too — its Add Review tab
  /// asks them to log in and keeps the link for the real page. Mid-
  /// registration (or before the intro is done) the share is dropped.
  Future<AppShellState?> _waitForShell() async {
    const maxAttempts = 25;
    const retryDelay = Duration(milliseconds: 200);
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (!_session.isInitializing) {
        if (_session.isAuthenticated && _session.user == null) return null;
        final state = AppShell.shellKey.currentState;
        if (state != null) return state;
      }
      await Future.delayed(retryDelay);
    }
    return null;
  }
}
