import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/state/session_controller.dart';
import '../../shared/utils/toast.dart';

class SendFeedbackPage extends StatefulWidget {
  const SendFeedbackPage({super.key});

  @override
  State<SendFeedbackPage> createState() => _SendFeedbackPageState();
}

class _SendFeedbackPageState extends State<SendFeedbackPage> {
  final _message = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = context.read<SessionController>();

    return Scaffold(
      appBar: AppBar(title: const Text('Send Feedback')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "We'd love to hear what's working, what isn't, or what you'd like to see next.",
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppTheme.secondaryText,
                  ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _message,
              maxLines: 6,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: "Tell us what's on your mind",
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _submitting
                    ? null
                    : () async {
                        final message = _message.text.trim();
                        if (message.isEmpty) return;

                        final navigator = Navigator.of(context);
                        final messenger = ScaffoldMessenger.of(context);

                        setState(() => _submitting = true);
                        final success = await session.apiService.submitFeedback(
                          session.token,
                          message,
                        );
                        if (!mounted) return;
                        setState(() => _submitting = false);

                        if (success) {
                          navigator.pop();
                          messenger.showToast('Thanks for your feedback!');
                        } else {
                          messenger.showErrorToast(session.lastErrorMessage.isNotEmpty
                              ? session.lastErrorMessage
                              : 'Unable to submit feedback');
                        }
                      },
                child: Text(_submitting ? 'Submitting...' : 'Submit'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
