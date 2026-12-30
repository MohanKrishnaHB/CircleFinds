import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../features/auth/login_sheet.dart';

/// What the Add Review / Ask Review tabs show a guest: what the feature is
/// and a login button right under it. After an existing account logs in,
/// AppShell swaps the real page into the same tab.
class GuestTabIntro extends StatelessWidget {
  const GuestTabIntro({
    super.key,
    required this.pageTitle,
    required this.icon,
    required this.heading,
    required this.description,
    required this.buttonLabel,
    required this.loginTitle,
  });

  const GuestTabIntro.addReview({super.key})
      : pageTitle = 'Add Review',
        icon = Icons.add_circle,
        heading = "Review something you've used to help your friends",
        description =
            'Your reviews help friends who trust you decide what to buy. It takes about a minute.',
        buttonLabel = 'Log in to add a review',
        loginTitle = 'Log in to add a review';

  const GuestTabIntro.askReview({super.key})
      : pageTitle = 'Ask Review',
        icon = Icons.reviews_rounded,
        heading = 'Not sure what to buy? Ask your friend circle',
        description =
            'Ask friends about a product before you buy it, and get honest answers from people you trust.',
        buttonLabel = 'Log in to ask for a review',
        loginTitle = 'Log in to ask your friend circle';

  final String pageTitle;
  final IconData icon;
  final String heading;
  final String description;
  final String buttonLabel;
  final String loginTitle;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(pageTitle),
        automaticallyImplyLeading: false,
        titleSpacing: AppTheme.rootTitleSpacing,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppTheme.alternate,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Icon(icon, size: 32, color: AppTheme.primaryText),
              ),
              const SizedBox(height: 18),
              Text(heading, style: textTheme.headlineMedium?.copyWith(fontSize: 24)),
              const SizedBox(height: 8),
              Text(
                description,
                style: textTheme.bodyLarge?.copyWith(color: AppTheme.secondaryText),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  onPressed: () => showLoginSheet(context, title: loginTitle),
                  child: Text(buttonLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
