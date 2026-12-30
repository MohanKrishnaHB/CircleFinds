import 'package:flutter/material.dart';

import '../../features/home/app_shell.dart';
import '../../app/theme/app_theme.dart';

/// A visual stand-in for AppShell's own bottom navigation bar, for pages
/// pushed on top of the shell (e.g. Product Detail, someone's Profile) that
/// would otherwise lose the bar entirely. Tapping an item pops back to the
/// shell root and switches to that tab, rather than tracking a real
/// "current tab" of its own — this page isn't actually one of the four tabs.
class AppBottomNavBar extends StatelessWidget {
  const AppBottomNavBar({super.key});

  void _goToTab(BuildContext context, int index) {
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
    AppShell.shellKey.currentState?.goToTab(index);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTheme.surface,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 1),
        child: SizedBox(
          height: 58,
          child: BottomNavigationBar(
            type: BottomNavigationBarType.fixed,
            backgroundColor: AppTheme.surface,
            elevation: 0,
            // No item on this bar actually represents "here" — this page
            // isn't one of the four tabs — Home is just a reasonable default.
            currentIndex: 0,
            onTap: (index) => _goToTab(context, index),
            showSelectedLabels: true,
            showUnselectedLabels: true,
            selectedFontSize: 11,
            unselectedFontSize: 11,
            iconSize: 27,
            selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
            items: const [
              BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
              BottomNavigationBarItem(icon: Icon(Icons.add_circle), label: 'Add Review'),
              BottomNavigationBarItem(icon: Icon(Icons.reviews_rounded), label: 'Ask Review'),
              BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
            ],
          ),
        ),
      ),
    );
  }
}
