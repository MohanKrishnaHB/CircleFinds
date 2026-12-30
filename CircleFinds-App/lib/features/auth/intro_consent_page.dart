import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';
import '../../shared/widgets/brand_logo.dart';

class IntroConsentPage extends StatefulWidget {
  const IntroConsentPage({
    super.key,
    required this.onContinue,
    required this.onLogin,
  });

  /// "Start exploring" on the last card — on to the guest Home.
  final VoidCallback onContinue;

  /// "I already have an account" — the guest Home with the login sheet up.
  final VoidCallback onLogin;

  @override
  State<IntroConsentPage> createState() => _IntroConsentPageState();
}

class _IntroConsentPageState extends State<IntroConsentPage> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  bool get _isLastPage => _currentPage == _pages.length - 1;

  final _pages = const [
    _IntroCardData(
      icon: Icons.verified_user_rounded,
      title: 'Trusted finds from your friend circle.',
      description:
          'No strangers, no fake reviews — every rating comes from someone in your friend circle.',
    ),
    _IntroCardData(
      icon: Icons.reviews_rounded,
      title: 'Ask your friend circle for a review',
      description:
          "Not sure what to buy? Ask your friends directly and get honest answers from people you trust.",
    ),
    _IntroCardData(
      icon: Icons.favorite_rounded,
      title: 'Give a review, help your friends',
      description:
          "Used something worth sharing? Leave a quick review so the people who trust you can decide with confidence.",
    ),
  ];

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _handlePrimaryAction() async {
    if (_isLastPage) {
      widget.onContinue();
      return;
    }

    await _pageController.nextPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  Future<void> _goToPreviousPage() async {
    if (_currentPage == 0) return;

    await _pageController.previousPage(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.primaryBackground,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const SizedBox(height: 8),
              const BrandMark(height: 76),
              const SizedBox(height: 14),
              const BrandWordmark(height: 32),
              const SizedBox(height: 6),
              Text(
                'Trusted finds from your friend circle.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: AppTheme.secondaryText,
                    ),
              ),
              const SizedBox(height: 18),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: _pages.length,
                  onPageChanged: (index) => setState(() => _currentPage = index),
                  itemBuilder: (context, index) {
                    final item = _pages[index];
                    return Container(
                      margin: const EdgeInsets.symmetric(vertical: 8),
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.transparent,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 84,
                            height: 84,
                            decoration: BoxDecoration(
                              color: AppTheme.alternate,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Icon(item.icon, size: 42, color: AppTheme.primaryText),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            item.title,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                                  fontSize: 24,
                                ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            item.description,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                  color: AppTheme.secondaryText,
                                ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Step ${_currentPage + 1} of ${_pages.length}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: AppTheme.secondaryText,
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(_pages.length, (index) {
                  final selected = index == _currentPage;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: selected ? 20 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: selected ? AppTheme.primary : AppTheme.alternate,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _currentPage == 0 ? null : _goToPreviousPage,
                      child: const Text('Previous'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _handlePrimaryAction,
                      child: Text(_isLastPage ? 'Start exploring' : 'Continue'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              TextButton(
                onPressed: widget.onLogin,
                child: const Text('I already have an account · Log in'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _IntroCardData {
  const _IntroCardData({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;
}
