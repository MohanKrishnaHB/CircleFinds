import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Inline autocomplete suggestions shown directly below a search field while
/// the user is typing, before a search has run for the current text.
class SuggestionsList extends StatelessWidget {
  const SuggestionsList({super.key, required this.suggestions, required this.onTap});

  final List<String> suggestions;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(color: Color(0x141F1A10), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final suggestion in suggestions)
            InkWell(
              onTap: () => onTap(suggestion),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    Icon(Icons.search, size: 18, color: AppTheme.secondaryText),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        suggestion,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: AppTheme.primaryText,
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// [SuggestionsList] that fades/expands in and out instead of popping, and
/// eases its height as the number of suggestions changes while typing.
/// Always in the tree — [visible] decides whether anything shows.
class AnimatedSuggestionsList extends StatelessWidget {
  const AnimatedSuggestionsList({
    super.key,
    required this.visible,
    required this.suggestions,
    required this.onTap,
    this.padding = EdgeInsets.zero,
  });

  final bool visible;
  final List<String> suggestions;
  final ValueChanged<String> onTap;

  /// Space around the list — part of what animates, so the gap above it
  /// collapses along with it.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        child: visible
            ? Padding(
                key: const ValueKey('visible'),
                padding: padding,
                child: SuggestionsList(suggestions: suggestions, onTap: onTap),
              )
            : const SizedBox(key: ValueKey('hidden'), width: double.infinity),
      ),
    );
  }
}
