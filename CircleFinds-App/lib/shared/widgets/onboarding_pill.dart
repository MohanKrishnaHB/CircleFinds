import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// A pill/tag button used across onboarding surfaces — the "which products
/// are you looking for" multi-select picker, and the "others on the app are
/// looking for" tap-to-act pills on the Add-Review prompts page.
class OnboardingPill extends StatelessWidget {
  const OnboardingPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.outlined = false,
  });

  final String label;
  final bool selected;
  final bool outlined;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary.withValues(alpha: 0.15) : AppTheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppTheme.primary
                : (outlined ? AppTheme.primary : AppTheme.secondaryText.withValues(alpha: 0.4)),
            width: selected ? 2.5 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppTheme.primary : AppTheme.primaryText,
          ),
        ),
      ),
    );
  }
}
