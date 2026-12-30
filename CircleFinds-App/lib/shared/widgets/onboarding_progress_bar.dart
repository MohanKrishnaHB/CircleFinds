import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// A thin "Step X of N" progress indicator shown below the AppBar on each
/// mandatory onboarding screen (Follow Suggestions, Seek Review, Add
/// Review) — gives the user a sense of how much is left before reaching
/// Home.
class OnboardingProgressBar extends StatelessWidget implements PreferredSizeWidget {
  const OnboardingProgressBar({super.key, required this.step, required this.totalSteps});

  final int step;
  final int totalSteps;

  // The step the last bar showed, so the next step's bar animates its fill
  // from there (forward or back) rather than appearing already filled.
  static int? _lastShownStep;

  @override
  Size get preferredSize => const Size.fromHeight(36);

  @override
  Widget build(BuildContext context) {
    final from = _lastShownStep ?? step - 1;
    _lastShownStep = step;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: from / totalSteps, end: step / totalSteps),
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => LinearProgressIndicator(
                value: value,
                minHeight: 6,
                backgroundColor: AppTheme.secondaryBackground,
                valueColor: const AlwaysStoppedAnimation(AppTheme.primary),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Step $step of $totalSteps',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: AppTheme.secondaryText,
                ),
          ),
        ],
      ),
    );
  }
}
