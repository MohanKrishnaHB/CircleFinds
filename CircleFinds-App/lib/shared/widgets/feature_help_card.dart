import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// A small circular "?" button that opens [showFeatureHelpCard] for the
/// same [heroTag] — placed in an AppBar's actions. Hero-tagged so the card
/// visibly grows out of this button and shrinks back into it, whether
/// opened by tapping here or auto-shown by the page itself.
class HelpIconButton extends StatelessWidget {
  const HelpIconButton({
    super.key,
    required this.heroTag,
    required this.icon,
    required this.title,
    required this.description,
    this.size = 20,
    this.shrinkWrap = false,
  });

  final String heroTag;
  final IconData icon;
  final String title;
  final String description;

  /// Icon glyph size — small by default (this is a subtle "learn more"
  /// affordance, not a primary action) so it never outweighs the label or
  /// text it sits next to.
  final double size;

  /// Drops the 48px minimum tap target, so the button doesn't make a row
  /// of plain text taller than the text itself.
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    return Hero(
      tag: heroTag,
      child: Material(
        type: MaterialType.transparency,
        shape: const CircleBorder(),
        child: IconButton(
          icon: Icon(Icons.help_outline, size: size, color: AppTheme.secondaryText),
          padding: EdgeInsets.zero,
          // Tap target scales with the icon itself (plus a small margin for
          // a comfortable touch area) so a small inline icon doesn't force
          // its row to a taller fixed height than the text next to it.
          constraints: BoxConstraints(minWidth: size + 8, minHeight: size + 8),
          visualDensity: VisualDensity.compact,
          style: shrinkWrap
              ? const ButtonStyle(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              : null,
          tooltip: 'What is this?',
          onPressed: () => showFeatureHelpCard(
            context,
            heroTag: heroTag,
            icon: icon,
            title: title,
            description: description,
          ),
        ),
      ),
    );
  }
}

/// Pushes [FeatureHelpCard] as a transparent-barrier overlay route, Hero-
/// tagged to fly out of (and, on dismiss, back into) whatever [heroTag]
/// widget is already on screen — normally a [HelpIconButton]. Safe to call
/// even if a [HelpIconButton] with the same tag isn't mounted (e.g. it
/// scrolled off) — Hero just fades in centered instead.
Future<void> showFeatureHelpCard(
  BuildContext context, {
  required String heroTag,
  required IconData icon,
  required String title,
  required String description,
  Duration? autoDismissAfter,
}) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (context, animation, secondaryAnimation) => Center(
        child: Hero(
          tag: heroTag,
          child: FeatureHelpCard(
            icon: icon,
            title: title,
            description: description,
            autoDismissAfter: autoDismissAfter,
          ),
        ),
      ),
    ),
  );
}

/// The explainer card itself — same look as the intro screen's swipeable
/// cards (icon circle + title + description), in a rounded elevated sheet.
/// When [autoDismissAfter] is set, a shrinking ring next to the close
/// button counts down and the card dismisses itself when it empties,
/// unless the viewer closes it (or taps outside) first.
class FeatureHelpCard extends StatefulWidget {
  const FeatureHelpCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.autoDismissAfter,
  });

  final IconData icon;
  final String title;
  final String description;
  final Duration? autoDismissAfter;

  @override
  State<FeatureHelpCard> createState() => _FeatureHelpCardState();
}

class _FeatureHelpCardState extends State<FeatureHelpCard>
    with SingleTickerProviderStateMixin {
  AnimationController? _timerController;

  @override
  void initState() {
    super.initState();
    final duration = widget.autoDismissAfter;
    if (duration != null) {
      final controller = AnimationController(vsync: this, duration: duration);
      _timerController = controller;
      controller.forward();
      controller.addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          Navigator.of(context).maybePop();
        }
      });
    }
  }

  @override
  void dispose() {
    _timerController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timerController = _timerController;
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 24),
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 30,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (timerController != null)
                        AnimatedBuilder(
                          animation: timerController,
                          builder: (context, _) => CircularProgressIndicator(
                            strokeWidth: 2,
                            value: 1 - timerController.value,
                            backgroundColor: AppTheme.alternate,
                            valueColor: const AlwaysStoppedAnimation(AppTheme.primary),
                          ),
                        ),
                      IconButton(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        icon: const Icon(Icons.close_rounded),
                        color: AppTheme.secondaryText,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppTheme.alternate,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(widget.icon, size: 36, color: AppTheme.primaryText),
              ),
              const SizedBox(height: 18),
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 21),
              ),
              const SizedBox(height: 10),
              Text(
                widget.description,
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Schedules [showFeatureHelpCard] to auto-open once, right after the first
/// frame — used on the Seek/Add-Review onboarding steps so the explainer
/// greets the viewer without them having to find the "?" button first.
void autoShowFeatureHelpCard(
  BuildContext context, {
  required String heroTag,
  required IconData icon,
  required String title,
  required String description,
  Duration autoDismissAfter = const Duration(seconds: 4),
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!context.mounted) return;
    unawaited(
      showFeatureHelpCard(
        context,
        heroTag: heroTag,
        icon: icon,
        title: title,
        description: description,
        autoDismissAfter: autoDismissAfter,
      ),
    );
  });
}
