import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// "In your contacts" — marks someone whose number is in the viewer's
/// synced phone contacts, so a real-life friend stands out among
/// suggestions and search results.
class InContactsLabel extends StatelessWidget {
  const InContactsLabel({super.key, this.center = false});

  /// Centre it under a centred name (suggestion cards) instead of
  /// left-aligning it.
  final bool center;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: [
        const Icon(Icons.contacts_outlined, size: 12, color: AppTheme.primary),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            'In your contacts',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: AppTheme.primary,
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ],
    );
  }
}
