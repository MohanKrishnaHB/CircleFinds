import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../app/theme/app_theme.dart';

/// The CircleFinds logomark — the star rising out of a circle — all in
/// primary blue, on light and dark screens alike. Shown bare, with no
/// frame or shadow, per the brand guide.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/logo/logomark_primary.svg',
      height: height,
      semanticsLabel: 'CircleFinds',
    );
  }
}

/// The "CircleFinds" wordmark (Poppins, outlined), for the current theme.
class BrandWordmark extends StatelessWidget {
  const BrandWordmark({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      AppTheme.isDark ? 'assets/logo/wordmark_color_dark.svg' : 'assets/logo/wordmark_color.svg',
      height: height,
      semanticsLabel: 'CircleFinds',
    );
  }
}
