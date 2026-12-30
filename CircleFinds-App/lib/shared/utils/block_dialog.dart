import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/state/session_controller.dart';
import 'toast.dart';

/// Confirms, then blocks [userId]. Shows the result as a snackbar and
/// resolves true only if the block went through.
Future<bool> confirmAndBlockUser(
  BuildContext context, {
  required int userId,
  required String userName,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(
        'Block @$userName?',
        style: TextStyle(color: Theme.of(dialogContext).colorScheme.onSurface),
      ),
      content: const Text(
        "They won't be able to follow you or see your content, and you won't see theirs. "
        'This also removes any existing follow between you.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: AppTheme.error),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Block'),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return false;

  final session = context.read<SessionController>();
  final messenger = ScaffoldMessenger.of(context);
  final success = await session.apiService.blockUser(session.token, userId);

  if (success) {
    messenger.showToast('Blocked @$userName', icon: Icons.block);
  } else {
    messenger.showErrorToast(session.lastErrorMessage.isNotEmpty ? session.lastErrorMessage : 'Unable to block user');
  }
  return success;
}
