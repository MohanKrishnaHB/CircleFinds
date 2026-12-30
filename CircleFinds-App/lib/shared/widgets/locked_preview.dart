import 'dart:ui';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// The "log in to see more" card for guests: a lock, a headline, an
/// optional line of detail and one button.
class LoginPromptCard extends StatelessWidget {
  const LoginPromptCard({
    super.key,
    required this.title,
    this.message,
    required this.buttonLabel,
    required this.onPressed,
    this.showLock = true,
  });

  final String title;
  final String? message;
  final String buttonLabel;
  final VoidCallback onPressed;
  final bool showLock;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.alternate),
        boxShadow: [
          BoxShadow(
            color: AppTheme.secondary.withValues(alpha: 0.12),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLock) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppTheme.alternate,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.lock_rounded, size: 18, color: AppTheme.secondary),
            ),
            const SizedBox(height: 10),
          ],
          Text(
            title,
            textAlign: TextAlign.center,
            style: textTheme.titleMedium?.copyWith(
              color: AppTheme.primaryText,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: 4),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: textTheme.bodySmall?.copyWith(color: AppTheme.secondaryText),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(onPressed: onPressed, child: Text(buttonLabel)),
          ),
        ],
      ),
    );
  }
}

/// Blurred stand-in content with a [LoginPromptCard] on top. [placeholder]
/// should be skeleton UI, never real hidden content — it only suggests
/// there's more.
class LockedPreview extends StatelessWidget {
  const LockedPreview({
    super.key,
    required this.placeholder,
    required this.card,
  });

  final Widget placeholder;
  final LoginPromptCard card;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        IgnorePointer(
          child: ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
            child: Opacity(opacity: 0.7, child: placeholder),
          ),
        ),
        Positioned(left: 8, right: 8, top: 12, child: card),
      ],
    );
  }

  /// Grey skeleton rows shaped like review cards, tall enough for the card.
  static Widget skeletonReviews({int count = 3}) {
    Widget bar(double widthFactor) => FractionallySizedBox(
          widthFactor: widthFactor,
          child: Container(
            height: 10,
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(
              color: AppTheme.separator,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
        );
    return Column(
      children: [
        for (var i = 0; i < count; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.alternate),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(radius: 18, backgroundColor: AppTheme.secondaryBackground),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [bar(0.35), bar(0.2), bar(0.95), bar(0.7)],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
