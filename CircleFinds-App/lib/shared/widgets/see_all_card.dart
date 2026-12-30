import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// The last item in a truncated horizontal row on Home: an arrow and "See
/// all", opening the full list.
class SeeAllCard extends StatelessWidget {
  const SeeAllCard({super.key, required this.onTap, required this.height, this.width = 110});

  final VoidCallback onTap;
  final double height;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Material(
        color: AppTheme.secondaryBackground,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.surface,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.arrow_forward_rounded, color: AppTheme.primaryText),
              ),
              const SizedBox(height: 10),
              Text(
                'See all',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
