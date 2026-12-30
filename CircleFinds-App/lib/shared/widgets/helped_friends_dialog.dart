import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import 'namaste_chick.dart';

/// The thank-you after a new review on a product friends asked about. Star
/// Chick pops in and does a namaste bow, then shrinks away as the card
/// takes its place: "Thanks!", the askers' photos overlapped, and "Thanks
/// for the review, and for helping Mohan and 5 others".
Future<void> showHelpedFriendsDialog(BuildContext context, List<PublicUser> askedBy) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 250),
    pageBuilder: (_, _, _) => _HelpedFriendsDialog(askedBy: askedBy),
    transitionBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  );
}

class _HelpedFriendsDialog extends StatefulWidget {
  const _HelpedFriendsDialog({required this.askedBy});

  final List<PublicUser> askedBy;

  @override
  State<_HelpedFriendsDialog> createState() => _HelpedFriendsDialogState();
}

class _HelpedFriendsDialogState extends State<_HelpedFriendsDialog> with SingleTickerProviderStateMixin {
  // One timeline: the chick pops in, bows once, then hands over to the card.
  static const _popInMs = 350;
  static const _bowMs = 2600;
  static const _swapMs = 500;
  static const _totalMs = _popInMs + _bowMs + _swapMs;
  static const _bowStart = _popInMs / _totalMs;
  static const _swapStart = (_popInMs + _bowMs) / _totalMs;

  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: _totalMs),
  )..forward();

  late final _popIn = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, _bowStart, curve: Curves.easeOutBack),
  );
  late final _bow = CurvedAnimation(parent: _controller, curve: const Interval(_bowStart, _swapStart));
  late final _swap = CurvedAnimation(
    parent: _controller,
    curve: const Interval(_swapStart, 1, curve: Curves.easeInOutCubic),
  );
  late final _cardIn = CurvedAnimation(
    parent: _controller,
    curve: const Interval(_swapStart, 1, curve: Curves.easeOutBack),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Tapping during the bow skips straight to the card.
  void _skipToCard() {
    if (_controller.value < _swapStart) _controller.value = _swapStart;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final swap = _swap.value;
        final chickShown = swap < 1;
        return Stack(
          alignment: Alignment.center,
          children: [
            if (chickShown)
              GestureDetector(
                onTap: _skipToCard,
                child: Opacity(
                  opacity: (_popIn.value.clamp(0.0, 1.0) * (1 - swap)).clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(0, -60 * swap),
                    child: Transform.scale(
                      scale: (0.5 + 0.5 * _popIn.value) * (1 - 0.4 * swap),
                      child: NamasteChick(progress: _bow, size: 180),
                    ),
                  ),
                ),
              ),
            if (swap > 0)
              IgnorePointer(
                ignoring: swap < 0.6,
                child: Opacity(
                  opacity: swap,
                  child: Transform.scale(
                    scale: 0.85 + 0.15 * _cardIn.value,
                    child: _ThanksCard(askedBy: widget.askedBy),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _ThanksCard extends StatelessWidget {
  const _ThanksCard({required this.askedBy});

  final List<PublicUser> askedBy;

  static String _name(PublicUser u) =>
      u.firstName.trim().isNotEmpty ? u.firstName.trim() : u.displayName;

  /// "Mohan", "Mohan and Priya", "Mohan and 5 others".
  String get _who {
    final first = _name(askedBy.first);
    return switch (askedBy.length) {
      1 => first,
      2 => '$first and ${_name(askedBy[1])}',
      _ => '$first and ${askedBy.length - 1} others',
    };
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Material(
          color: AppTheme.surface,
          borderRadius: BorderRadius.circular(24),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Thanks!',
                  style: textTheme.headlineSmall?.copyWith(
                    color: AppTheme.primaryText,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 14),
                _AvatarStack(users: askedBy),
                const SizedBox(height: 14),
                Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: 'Thanks for the review, and for helping '),
                      TextSpan(
                        text: _who,
                        style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primaryText),
                      ),
                      TextSpan(
                        text: askedBy.length == 1
                            ? ', who asked about it.'
                            : ', who asked about it. Your friend circle appreciates it.',
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(color: AppTheme.secondaryText, height: 1.4),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Up to 4 small photos overlapping left to right, the first on top, with a
/// "+N" bubble for the rest.
class _AvatarStack extends StatelessWidget {
  const _AvatarStack({required this.users});

  final List<PublicUser> users;

  static const _size = 32.0;
  static const _overlap = 10.0;
  static const _maxShown = 4;

  @override
  Widget build(BuildContext context) {
    final shown = users.take(_maxShown).toList();
    final extra = users.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    final width = _size + (count - 1) * (_size - _overlap);

    Widget ring(Widget child) => Container(
      width: _size,
      height: _size,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: AppTheme.surface, shape: BoxShape.circle),
      child: child,
    );

    return SizedBox(
      width: width,
      height: _size,
      child: Stack(
        children: [
          // Painted last-to-first so the first friend sits on top.
          if (extra > 0)
            Positioned(
              left: shown.length * (_size - _overlap),
              child: ring(
                CircleAvatar(
                  backgroundColor: AppTheme.fill,
                  child: Text(
                    '+$extra',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: AppTheme.primaryText,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          for (var i = shown.length - 1; i >= 0; i--)
            Positioned(
              left: i * (_size - _overlap),
              child: ring(
                CircleAvatar(
                  backgroundColor: AppTheme.fill,
                  backgroundImage: shown[i].profilePhoto.isNotEmpty
                      ? NetworkImage(shown[i].profilePhoto)
                      : null,
                  child: shown[i].profilePhoto.isEmpty
                      ? Icon(Icons.person, size: 14, color: AppTheme.separator)
                      : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
