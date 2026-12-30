import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

class ActionSheetItem<T> {
  const ActionSheetItem({
    required this.value,
    required this.icon,
    required this.label,
    this.destructive = false,
  });

  final T value;
  final IconData icon;
  final String label;

  /// Drawn in the error color (block, delete).
  final bool destructive;
}

/// The app's ⋮ menu: a list of actions sliding up from the bottom, with an
/// optional [title] naming what they act on and [footer] under the list.
/// Long lists scroll. Resolves to the tapped item's value, or null if
/// dismissed (swipe down / tap outside).
Future<T?> showActionSheet<T>(
  BuildContext context, {
  String? title,
  required List<ActionSheetItem<T>> items,
  Widget? footer,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: AppTheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) => Padding(
      // Bottom: about one list item's worth of space under the last action.
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12 + 56),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: AppTheme.separator,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          if (title != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                      color: AppTheme.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            const Divider(height: 1),
          ],
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in items)
                    ListTile(
                      leading: Icon(
                        item.icon,
                        color: item.destructive ? AppTheme.error : null,
                      ),
                      title: Text(
                        item.label,
                        style: item.destructive ? const TextStyle(color: AppTheme.error) : null,
                      ),
                      onTap: () => Navigator.pop(sheetContext, item.value),
                    ),
                  ?footer,
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
