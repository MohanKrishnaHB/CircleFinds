import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

const _slideDuration = Duration(milliseconds: 280);

/// Text tabs (e.g. Product Detail's Friend Reviews / AI Summary, a
/// profile's Products / Asks): just the labels, with a short underline the
/// width of the selected label sliding between them. No tap ripple. Pair
/// with [SlidingTabContent].
class SlidingTabSelector extends StatelessWidget {
  const SlidingTabSelector({
    super.key,
    required this.labels,
    required this.selected,
    required this.onSelected,
    this.margin = const EdgeInsets.only(bottom: 14),
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry margin;

  static const double _underlineHeight = 2.5;

  @override
  Widget build(BuildContext context) {
    final baseStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700);
    final textScaler = MediaQuery.textScalerOf(context);
    final labelPainter = TextPainter(
      text: TextSpan(text: labels[selected], style: baseStyle),
      textDirection: Directionality.of(context),
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final labelWidth = labelPainter.width;
    labelPainter.dispose();

    return Padding(
      padding: margin,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tabWidth = constraints.maxWidth / labels.length;
          final underlineWidth = labelWidth.clamp(0.0, tabWidth);
          return Stack(
            children: [
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelected(i),
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 10),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: _slideDuration,
                              style: baseStyle!.copyWith(
                                color: selected == i ? AppTheme.primaryText : AppTheme.secondaryText,
                              ),
                              child: Text(labels[i], maxLines: 1),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              AnimatedPositioned(
                duration: _slideDuration,
                curve: Curves.easeOutCubic,
                bottom: 0,
                left: tabWidth * selected + (tabWidth - underlineWidth) / 2,
                width: underlineWidth,
                height: _underlineHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppTheme.primary,
                    borderRadius: BorderRadius.circular(_underlineHeight),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Slides tab content sideways on a switch: a tab to the right of the
/// previous one comes in from the right while the old one leaves to the
/// left, and the reverse going back. [child] is the selected tab's content.
///
/// With [onSelected], swiping across the content moves to the neighbouring
/// tab: finger right-to-left to the tab on the right, left-to-right to the
/// one on the left. A drag past the first or last of [count] tabs is
/// handed to [onDragPastEdge] instead, live, as it happens (e.g. to drag
/// the bottom-nav tabs).
class SlidingTabContent extends StatefulWidget {
  const SlidingTabContent({
    super.key,
    required this.selected,
    required this.child,
    this.count = 2,
    this.onSelected,
    this.onDragPastEdge,
  });

  final int selected;
  final Widget child;
  final int count;
  final ValueChanged<int>? onSelected;
  /// Starts the outer drag a past-the-edge drag is handed to; called with
  /// a callback for when that drag is done.
  final Drag Function(DragStartDetails details, VoidCallback onDone)? onDragPastEdge;

  @override
  State<SlidingTabContent> createState() => _SlidingTabContentState();
}

class _SlidingTabContentState extends State<SlidingTabContent> {
  late int _previous = widget.selected;
  bool _toRight = true;

  @override
  void didUpdateWidget(SlidingTabContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != _previous) {
      _toRight = widget.selected > _previous;
      _previous = widget.selected;
    }
  }

  DragStartDetails? _dragStart;
  // The outer drag this one was handed to, once it went past the edge.
  Drag? _outerDrag;

  void _onDragStart(DragStartDetails details) {
    _dragStart = details;
    _outerDrag = null;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final start = _dragStart;
    final delta = details.primaryDelta ?? 0;
    if (start != null && delta != 0) {
      // The first movement decides: toward a tab that exists switches
      // tabs on release; past the edge goes to the outer drag from here.
      _dragStart = null;
      final next = widget.selected + (delta < 0 ? 1 : -1);
      final onDragPastEdge = widget.onDragPastEdge;
      if ((next < 0 || next >= widget.count) && onDragPastEdge != null) {
        _outerDrag = onDragPastEdge(start, () => _outerDrag = null);
      }
    }
    _outerDrag?.update(details);
  }

  void _onDragEnd(DragEndDetails details) {
    final outer = _outerDrag;
    if (outer != null) {
      outer.end(details);
      return;
    }
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 300) return;
    final next = widget.selected + (velocity < 0 ? 1 : -1);
    if (next >= 0 && next < widget.count) widget.onSelected!(next);
  }

  void _onDragCancel() => _outerDrag?.cancel();

  @override
  Widget build(BuildContext context) {
    final content = _buildSwitcher();
    if (widget.onSelected == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: content,
    );
  }

  Widget _buildSwitcher() {
    final current = ValueKey(widget.selected);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: _slideDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          children: [...previousChildren, ?currentChild],
        ),
        transitionBuilder: (child, animation) {
          // Outgoing children run the animation in reverse (1 → 0), so
          // their begin offset is where they exit to.
          final incoming = child.key == current;
          final dx = incoming == _toRight ? 1.0 : -1.0;
          return SlideTransition(
            position: Tween(
              begin: Offset(dx, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          );
        },
        child: KeyedSubtree(key: current, child: widget.child),
      ),
    );
  }
}
