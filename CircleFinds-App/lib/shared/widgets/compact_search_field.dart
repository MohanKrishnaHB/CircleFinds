import 'package:flutter/material.dart';

/// Matches Home's quick-search bar sizing exactly (about 46 tall, 16pt
/// text), so every real search TextField in the app looks the same
/// height/width/text-size regardless of which page it's on. A bare
/// TextField with just a smaller contentPadding/font still renders tall,
/// because IconButton reserves a 48x48 minimum tap target no matter what
/// size its Icon is given — so this also strips the suffix/prefix slot's
/// forced minimum size. Use
/// [compactIconButton] for anything placed in [prefixIcon]/[suffixIcon].
class CompactSearchField extends StatelessWidget {
  const CompactSearchField({
    super.key,
    required this.controller,
    this.focusNode,
    this.autofocus = false,
    required this.hintText,
    this.onChanged,
    this.onSubmitted,
    this.prefixIcon,
    this.suffixIcon,
    this.dismissKeyboardOnTapOutside = false,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final bool autofocus;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? prefixIcon;
  final Widget? suffixIcon;

  /// Any tap outside the field — on a card, a tab, empty space — puts the
  /// keyboard away. Off by default: pages that search when the field loses
  /// focus (Add Review, Search) handle that moment themselves.
  final bool dismissKeyboardOnTapOutside;

  /// A compact replacement for a plain IconButton inside this field's
  /// prefix/suffix — IconButton's own default 48x48 minimum tap target is
  /// exactly what makes an otherwise-compact TextField render tall.
  static Widget compactIconButton({
    required IconData icon,
    required VoidCallback? onPressed,
    String? tooltip,
  }) {
    return IconButton(
      icon: Icon(icon, size: 22),
      onPressed: onPressed,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      visualDensity: VisualDensity.compact,
    );
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      autofocus: autofocus,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onTapOutside: dismissKeyboardOnTapOutside
          ? (_) => FocusManager.instance.primaryFocus?.unfocus()
          : null,
      style: const TextStyle(fontSize: 16),
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        hintText: hintText,
        hintStyle: const TextStyle(fontSize: 16),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        prefixIcon: prefixIcon,
        prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 20),
        suffixIcon: suffixIcon,
        suffixIconConstraints: const BoxConstraints(minHeight: 20),
      ),
    );
  }
}
