import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/services/contact_sync_service.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';

class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key});

  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> with WidgetsBindingObserver {
  static const _contacts = ContactSyncService();
  PermissionStatus? _contactsStatus;
  PermissionStatus? _notificationsStatus;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Turning a permission off happens in the OS Settings app; pick up the
  // change when the user comes back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final contacts = await _contacts.status();
    final notifications = await PushService.instance.status();
    if (!mounted) return;
    setState(() {
      _contactsStatus = contacts;
      _notificationsStatus = notifications;
    });
  }

  /// What the permission is for, with Allow — or, once allowed, a way to
  /// stop. Stopping always goes through OS Settings: an in-app "off" would
  /// leave the OS permission granted and every other entry point using it.
  Future<void> _explain({
    required String title,
    required String message,
    required bool granted,
    required String stopLabel,
    required Future<void> Function() onAllow,
  }) async {
    final allow = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(
          granted ? '$message\n\nTo stop, turn it off for CircleFinds in Settings.' : message,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, !granted),
            child: Text(granted ? stopLabel : 'Allow'),
          ),
        ],
      ),
    );
    if (allow == null || !mounted) return;
    if (!allow) {
      await openAppSettings();
      return;
    }
    setState(() => _busy = true);
    await onAllow();
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
  }

  Future<void> _onTapContacts(bool granted) => _explain(
        title: 'Contacts',
        message: ContactSyncService.rationaleMessage,
        granted: granted,
        stopLabel: 'Stop syncing',
        onAllow: () async {
          await _contacts.requestAndSync(context, context.read<SessionController>());
        },
      );

  Future<void> _onTapNotifications(bool granted) => _explain(
        title: 'Notifications',
        message: PushService.rationaleMessage,
        granted: granted,
        stopLabel: 'Turn off',
        onAllow: () async {
          await PushService.instance.requestFromSettings(context);
        },
      );

  Widget _tile({
    required IconData icon,
    required String title,
    required bool granted,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(
        granted ? 'Allowed' : 'Not allowed',
        style: TextStyle(color: granted ? AppTheme.primary : AppTheme.secondaryText),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: _busy ? null : onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final contacts = _contactsStatus;
    final notifications = _notificationsStatus;
    return Scaffold(
      appBar: AppBar(title: const Text('Permissions')),
      body: contacts == null || notifications == null
          ? const SizedBox.shrink()
          : ListView(
              children: [
                _tile(
                  icon: Icons.contacts_outlined,
                  title: 'Contacts',
                  granted: contacts.isGranted,
                  onTap: () => _onTapContacts(contacts.isGranted),
                ),
                _tile(
                  icon: Icons.notifications_outlined,
                  title: 'Notifications',
                  granted: notifications.isGranted,
                  onTap: () => _onTapNotifications(notifications.isGranted),
                ),
              ],
            ),
    );
  }
}
