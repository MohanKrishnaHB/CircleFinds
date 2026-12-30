import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// The app's root navigator (set on MaterialApp) — toasts go on its
/// overlay, so they show above every page and survive the navigation that
/// often follows the action they confirm.
final rootNavigatorKey = GlobalKey<NavigatorState>();

OverlayEntry? _currentToast;

/// The app's messages: a short card that slides down from the top of the
/// screen and goes away on its own (or on a tap / swipe up). Called on a
/// [ScaffoldMessengerState] like a snack bar, though it's drawn on the root
/// overlay rather than at the bottom of the screen.
extension ToastMessenger on ScaffoldMessengerState {
  /// A confirmation, with a check, acknowledging something the user just
  /// did ("Review added", "Asked your friend circle").
  void showToast(
    String message, {
    IconData icon = Icons.check_circle_rounded,
    Color iconColor = AppTheme.success,
    Duration duration = const Duration(milliseconds: 2500),
  }) {
    final overlay = rootNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _currentToast?.remove();
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TopToast(
        message: message,
        icon: icon,
        iconColor: iconColor,
        duration: duration,
        onDismissed: () {
          if (_currentToast == entry) _currentToast = null;
          if (entry.mounted) entry.remove();
        },
      ),
    );
    _currentToast = entry;
    overlay.insert(entry);
  }

  /// Something went wrong, or needs fixing first ("Delete failed",
  /// "Please enter the product name").
  void showErrorToast(String message) => showToast(
        message,
        icon: Icons.error_outline_rounded,
        iconColor: AppTheme.error,
        duration: const Duration(milliseconds: 3500),
      );
}

class _TopToast extends StatefulWidget {
  const _TopToast({
    required this.message,
    required this.icon,
    required this.iconColor,
    required this.duration,
    required this.onDismissed,
  });

  final String message;
  final IconData icon;
  final Color iconColor;
  final Duration duration;
  final VoidCallback onDismissed;

  @override
  State<_TopToast> createState() => _TopToastState();
}

class _TopToastState extends State<_TopToast> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    reverseDuration: const Duration(milliseconds: 200),
  );
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  Timer? _timer;
  bool _dismissing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _timer = Timer(widget.duration, _dismiss);
  }

  Future<void> _dismiss() async {
    if (_dismissing) return;
    _dismissing = true;
    _timer?.cancel();
    await _controller.reverse();
    widget.onDismissed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: MediaQuery.paddingOf(context).top + 8,
      left: 16,
      right: 16,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, -1.4), end: Offset.zero).animate(_curve),
        child: FadeTransition(
          opacity: _curve,
          child: GestureDetector(
            onTap: _dismiss,
            onVerticalDragEnd: (details) {
              if ((details.primaryVelocity ?? 0) < 0) _dismiss();
            },
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Material(
                  color: AppTheme.toastBackground,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Row(
                      children: [
                        Icon(widget.icon, color: widget.iconColor, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            widget.message,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
