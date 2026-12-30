import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/notification_preferences.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/toast.dart';

/// Which push notifications the user gets — one switch per tier of the
/// backend's notification rules. Reached from the Notifications page's gear
/// and Profile's menu.
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  State<NotificationSettingsPage> createState() => _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage>
    with WidgetsBindingObserver {
  NotificationPreferences? _prefs;
  bool _loadFailed = false;
  PermissionStatus? _osStatus;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _refreshOsStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the OS Settings app.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshOsStatus();
  }

  Future<void> _refreshOsStatus() async {
    final status = await PushService.instance.status();
    if (mounted) setState(() => _osStatus = status);
  }

  Future<void> _load() async {
    final session = context.read<SessionController>();
    final prefs = await session.apiService.getNotificationPreferences(session.token);
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _loadFailed = prefs == null;
    });
  }

  Future<void> _set(String key, bool value) async {
    final previous = _prefs;
    if (previous == null) return;
    final session = context.read<SessionController>();
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _prefs = NotificationPreferences.fromJson({
          NotificationPreferences.answersAndRequestsKey: previous.answersAndRequests,
          NotificationPreferences.likesAndFollowersKey: previous.likesAndFollowers,
          NotificationPreferences.friendsAsksKey: previous.friendsAsks,
          key: value,
        }));
    final saved = await session.apiService.updateNotificationPreferences(session.token, {key: value});
    if (!mounted) return;
    if (saved == null) {
      setState(() => _prefs = previous);
      messenger.showErrorToast('Could not save. Try again.');
    } else {
      setState(() => _prefs = saved);
    }
  }

  Future<void> _turnOn() async {
    await PushService.instance.requestFromSettings(context);
    await _refreshOsStatus();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    final osOff = _osStatus != null && !_osStatus!.isGranted;
    return Scaffold(
      appBar: AppBar(title: const Text('Notification settings')),
      body: ListView(
        children: [
          if (osOff)
            Card(
              margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: const Text('Notifications are off on this phone'),
                subtitle: const Text(PushService.rationaleMessage),
                trailing: FilledButton(onPressed: _turnOn, child: const Text('Turn on')),
              ),
            ),
          if (prefs == null && !_loadFailed)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_loadFailed)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                children: [
                  Text(
                    "Couldn't load your settings.",
                    style: TextStyle(color: AppTheme.secondaryText),
                  ),
                  TextButton(
                    onPressed: () {
                      setState(() => _loadFailed = false);
                      _load();
                    },
                    child: const Text('Try again'),
                  ),
                ],
              ),
            ),
          if (prefs != null) ...[
            SwitchListTile(
              title: const Text('Answers and requests'),
              subtitle: const Text(
                'When a friend reviews something you asked about, and follow requests.',
              ),
              value: prefs.answersAndRequests,
              onChanged: (v) => _set(NotificationPreferences.answersAndRequestsKey, v),
            ),
            SwitchListTile(
              title: const Text('Likes and followers'),
              subtitle: const Text('Likes on your reviews and new followers, grouped together.'),
              value: prefs.likesAndFollowers,
              onChanged: (v) => _set(NotificationPreferences.likesAndFollowersKey, v),
            ),
            SwitchListTile(
              title: const Text("Friends' asks"),
              subtitle: const Text(
                'What your friends want reviews of. At most one a day, in the evening.',
              ),
              value: prefs.friendsAsks,
              onChanged: (v) => _set(NotificationPreferences.friendsAsksKey, v),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Text(
                'Everything still shows in your notifications list. Notifications '
                'that come in overnight wait until morning.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
