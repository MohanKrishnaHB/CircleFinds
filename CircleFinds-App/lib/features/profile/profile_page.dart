import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/app_config.dart';
import '../../core/state/session_controller.dart';
import '../../core/state/theme_controller.dart';
import '../../shared/utils/share_utils.dart';
import '../../shared/widgets/action_sheet.dart';
import '../auth/login_sheet.dart';
import '../home/app_shell.dart';
import '../notifications/notification_settings_page.dart';
import '../../shared/utils/toast.dart';
import 'follow_requests_page.dart';
import 'permissions_page.dart';
import 'send_feedback_page.dart';
import 'update_profile_page.dart';
import 'user_profile_page.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionController>();
    final user = session.user;
    if (session.isGuest || user == null) return const _GuestProfile();

    // Same page as anyone else's profile, with your settings behind ☰.
    // Keyed on what Update Profile can change, so an edit made from the
    // menu reloads the page.
    return UserProfilePage(
      key: ValueKey((user.id, user.displayName, user.userName, user.profilePhoto)),
      userId: user.id,
      isTab: true,
      onOwnMenu: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const _SettingsPage()),
      ),
    );
  }
}

/// Your own settings and account actions, grouped by what they're for.
/// Opened from the ☰ button on your own profile.
class _SettingsPage extends StatelessWidget {
  const _SettingsPage();

  @override
  Widget build(BuildContext context) {
    final session = context.read<SessionController>();

    void push(Widget page, {bool fullscreenDialog = false}) => Navigator.push(
          context,
          MaterialPageRoute(fullscreenDialog: fullscreenDialog, builder: (_) => page),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _SettingsGroup(
            title: 'Your profile',
            children: [
              _SettingsTile(
                icon: Icons.edit_outlined,
                label: 'Update Profile',
                onTap: () => push(const UpdateProfilePage(), fullscreenDialog: true),
              ),
              _SettingsTile(
                icon: Icons.person_add_alt_outlined,
                label: 'Follow Requests',
                onTap: () => push(const FollowRequestsPage()),
              ),
            ],
          ),
          _SettingsGroup(
            title: 'Preferences',
            children: [
              _SettingsTile(
                icon: Icons.notifications_outlined,
                label: 'Notifications',
                onTap: () => push(const NotificationSettingsPage()),
              ),
              ListenableBuilder(
                listenable: ThemeController.instance,
                builder: (context, _) => _SettingsTile(
                  icon: Icons.dark_mode_outlined,
                  label: 'Appearance',
                  value: switch (ThemeController.instance.mode) {
                    ThemeMode.light => 'Light',
                    ThemeMode.dark => 'Dark',
                    ThemeMode.system => 'Same as device',
                  },
                  onTap: () => _chooseAppearance(context),
                ),
              ),
              _SettingsTile(
                icon: Icons.privacy_tip_outlined,
                label: 'Permissions',
                onTap: () => push(const PermissionsPage()),
              ),
            ],
          ),
          _SettingsGroup(
            title: 'Share & support',
            children: [
              _SettingsTile(
                icon: Icons.ios_share,
                label: 'Share with Friends',
                onTap: () => shareText(
                  context,
                  'Hey, Here are my recommendations of online products\n${AppConfig.websiteUrl}/app',
                ),
              ),
              _SettingsTile(
                icon: Icons.feedback_outlined,
                label: 'Send Feedback',
                onTap: () => push(const SendFeedbackPage(), fullscreenDialog: true),
              ),
            ],
          ),
          _SettingsGroup(
            title: 'Account',
            children: [
              _SettingsTile(
                icon: Icons.logout,
                label: 'Logout',
                onTap: () async {
                  await session.signOut();
                  if (!context.mounted) return;
                  _returnToGuestHome(context);
                },
              ),
              _SettingsTile(
                icon: Icons.delete_forever_outlined,
                label: 'Delete Account',
                destructive: true,
                onTap: () => _deleteAccount(context, session),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Center(child: _VersionFooter()),
        ],
      ),
    );
  }
}

/// A titled, rounded block of settings rows.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: AppTheme.secondaryText,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          Material(
            color: AppTheme.secondaryBackground,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0) const Divider(height: 1, indent: 56),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// The current choice, shown on the right (e.g. Appearance's mode).
  final String? value;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppTheme.error : AppTheme.primaryText;
    final value = this.value;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null)
            Text(value, style: TextStyle(color: AppTheme.secondaryText)),
          if (!destructive) Icon(Icons.chevron_right, color: AppTheme.secondaryText),
        ],
      ),
      onTap: onTap,
    );
  }
}

/// Light / Dark / System, with a check on the current choice.
Future<void> _chooseAppearance(BuildContext context) async {
  final theme = ThemeController.instance;
  ActionSheetItem<ThemeMode> item(ThemeMode mode, IconData icon, String label) => ActionSheetItem(
        value: mode,
        icon: theme.mode == mode ? Icons.check_rounded : icon,
        label: label,
      );
  final mode = await showActionSheet<ThemeMode>(
    context,
    title: 'Appearance',
    items: [
      item(ThemeMode.system, Icons.brightness_auto_outlined, 'Same as device'),
      item(ThemeMode.light, Icons.light_mode_outlined, 'Light'),
      item(ThemeMode.dark, Icons.dark_mode_outlined, 'Dark'),
    ],
  );
  if (mode != null) await theme.setMode(mode);
}

Future<void> _deleteAccount(BuildContext context, SessionController session) async {
  if (session.isBusy) return;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        'Delete account?',
        style: TextStyle(
          color: Theme.of(dialogContext).colorScheme.onSurface,
        ),
      ),
      content: const Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'We take account deletion seriously: once deleted, all your data is gone for good and cannot be recovered.',
          ),
          SizedBox(height: 8),
          Text(
            'Your username will be immediately available for others to use.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppTheme.error),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Delete'),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return;

  final success = await session.deleteAccount();
  if (!context.mounted) return;

  if (success) {
    _returnToGuestHome(context);
  } else {
    ScaffoldMessenger.of(context).showErrorToast(session.lastErrorMessage.isNotEmpty
        ? session.lastErrorMessage
        : 'Unable to delete account');
  }
}

/// After logout/delete the shell this page lives in turns into the guest
/// shell by itself (it watches the session) — just close anything stacked
/// on top and show Home.
void _returnToGuestHome(BuildContext context) {
  Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
  AppShell.shellKey.currentState?.goToTab(0);
}

/// The Profile tab for someone browsing without an account.
class _GuestProfile extends StatelessWidget {
  const _GuestProfile();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        automaticallyImplyLeading: false,
        titleSpacing: AppTheme.rootTitleSpacing,
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 24),
          Center(
            child: CircleAvatar(
              radius: 40,
              backgroundColor: AppTheme.fill,
              child: Icon(Icons.person, size: 40, color: AppTheme.separator),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Your finds will live here',
            textAlign: TextAlign.center,
            style: textTheme.headlineMedium?.copyWith(fontSize: 22),
          ),
          const SizedBox(height: 8),
          Text(
            'Log in to keep track of your reviews, see who follows you, and get answers when you ask your friend circle.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText),
          ),
          const SizedBox(height: 20),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => showLoginSheet(context, title: 'Log in to CircleFinds'),
            child: const Text('Log in or sign up'),
          ),
          const SizedBox(height: 32),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.policy_outlined),
            title: const Text('Privacy Policy'),
            onTap: () => launchUrl(Uri.parse('${AppConfig.websiteUrl}/privacy/')),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Terms of Service'),
            onTap: () => launchUrl(Uri.parse('${AppConfig.websiteUrl}/terms/')),
          ),
          const SizedBox(height: 16),
          const Center(child: _VersionFooter()),
        ],
      ),
    );
  }
}

class _VersionFooter extends StatelessWidget {
  const _VersionFooter();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null) return const SizedBox.shrink();
        return Text(
          'Version ${info.version}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
        );
      },
    );
  }
}
