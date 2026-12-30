import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/screenshot_mode.dart';

/// One stop on a spotlight tour: the widget behind [targetKey], with a
/// short explainer. [adjust] narrows the highlighted area when the keyed
/// widget is bigger than the thing being explained (e.g. one tab of a
/// tab bar).
class SpotlightStep {
  const SpotlightStep({
    required this.targetKey,
    required this.icon,
    required this.title,
    required this.description,
    this.adjust,
  });

  final GlobalKey targetKey;
  final IconData icon;
  final String title;
  final String description;
  final Rect Function(Rect target)? adjust;
}

/// A one-time coach mark: dims the screen except for a rounded cut-out
/// around the widget behind [targetKey], with a short explainer card
/// beside it. Shown only the first time for [seenKey] (remembered on the
/// device); tapping anywhere dismisses it.
Future<void> showSpotlightTipOnce(
  BuildContext context, {
  required GlobalKey targetKey,
  required String seenKey,
  required IconData icon,
  required String title,
  required String description,
}) =>
    showSpotlightTourOnce(
      context,
      seenKey: seenKey,
      steps: [SpotlightStep(targetKey: targetKey, icon: icon, title: title, description: description)],
    );

/// A one-time tour: [showSpotlightTipOnce] for each of [steps] in turn
/// ("Next" or a tap anywhere moves on; "Skip" ends it). Steps whose widget
/// isn't on screen are left out. Shown only the first time for [seenKey].
Future<void> showSpotlightTourOnce(
  BuildContext context, {
  required String seenKey,
  required List<SpotlightStep> steps,
}) async {
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(seenKey) ?? false) return;
  if (!context.mounted) return;
  if (await showSpotlightTour(context, steps: steps)) await prefs.setBool(seenKey, true);
}

/// The tour itself, seen before or not (e.g. replayed from a menu).
/// Resolves to whether any step was on screen to show.
Future<bool> showSpotlightTour(
  BuildContext context, {
  required List<SpotlightStep> steps,
}) async {
  if (ScreenshotMode.enabled) return false;
  final shown = [
    for (final step in steps)
      if (_targetRect(step) case final rect?) (step, rect),
  ];
  if (shown.isEmpty) return false;

  for (var i = 0; i < shown.length; i++) {
    if (!context.mounted) return true;
    final (step, target) = shown[i];
    final keepGoing = await Navigator.of(context, rootNavigator: true).push<bool>(
      PageRouteBuilder<bool>(
        opaque: false,
        barrierDismissible: false,
        transitionDuration: const Duration(milliseconds: 250),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, _, _) => _SpotlightTip(
          target: target,
          icon: step.icon,
          title: step.title,
          description: step.description,
          progress: shown.length > 1 ? '${i + 1} of ${shown.length}' : null,
          isLast: i == shown.length - 1,
        ),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (keepGoing == false) return true;
  }
  return true;
}

Rect? _targetRect(SpotlightStep step) {
  final box = step.targetKey.currentContext?.findRenderObject() as RenderBox?;
  if (box == null || !box.attached || !box.hasSize) return null;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return step.adjust?.call(rect) ?? rect;
}

class _SpotlightTip extends StatelessWidget {
  const _SpotlightTip({
    required this.target,
    required this.icon,
    required this.title,
    required this.description,
    this.progress,
    this.isLast = true,
  });

  final Rect target;
  final IconData icon;
  final String title;
  final String description;

  /// "2 of 5" on a multi-step tour; null for a single tip.
  final String? progress;
  final bool isLast;

  static const _holePadding = 6.0;
  static const _gap = 14.0;

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final hole = target.inflate(_holePadding);
    // The card goes below the target when there's room, else above.
    final below = hole.bottom + 220 < screen.height;
    final textTheme = Theme.of(context).textTheme;

    final card = Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(20),
      elevation: 8,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppTheme.primary, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: textTheme.titleMedium?.copyWith(
                      color: AppTheme.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText, height: 1.4),
            ),
            Row(
              children: [
                if (progress != null)
                  Text(progress!, style: textTheme.labelMedium?.copyWith(color: AppTheme.secondaryText)),
                const Spacer(),
                if (!isLast)
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text('Skip', style: TextStyle(color: AppTheme.secondaryText)),
                  ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(isLast ? 'Got it' : 'Next'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.pop(context, true),
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: _HolePainter(hole)),
          ),
          // A soft blue ring around the highlighted button.
          Positioned.fromRect(
            rect: hole,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(hole.height / 2),
                  border: Border.all(color: AppTheme.primary, width: 2),
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            top: below ? hole.bottom + _gap : null,
            bottom: below ? null : screen.height - hole.top + _gap,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 400),
                child: card,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HolePainter extends CustomPainter {
  _HolePainter(this.hole);

  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRRect(RRect.fromRectAndRadius(hole, Radius.circular(hole.height / 2))),
    );
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.65));
  }

  @override
  bool shouldRepaint(_HolePainter oldDelegate) => oldDelegate.hole != hole;
}
