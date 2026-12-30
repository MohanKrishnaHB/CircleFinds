import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/state/session_controller.dart';
import 'toast.dart';

/// Shows a reason-entry dialog, then submits a report for [contentType]
/// ('review', 'seek_request', or 'user') + [objectId] if confirmed.
Future<void> showReportDialog(
  BuildContext context, {
  required String contentType,
  required int objectId,
  required String title,
}) async {
  final reasonController = TextEditingController();
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title, style: TextStyle(color: Theme.of(dialogContext).colorScheme.onSurface)),
      content: TextField(
        controller: reasonController,
        maxLines: 3,
        autofocus: true,
        decoration: const InputDecoration(hintText: "What's wrong? (optional)"),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Submit Report'),
        ),
      ],
    ),
  );

  if (confirmed != true || !context.mounted) return;

  final session = context.read<SessionController>();
  final messenger = ScaffoldMessenger.of(context);
  final success = await session.apiService.reportContent(
    session.token,
    contentType,
    objectId,
    reason: reasonController.text.trim(),
  );
  if (!context.mounted) return;
  if (success) {
    messenger.showToast('Report submitted. Thank you.');
  } else {
    messenger.showErrorToast('Unable to submit report');
  }
}
