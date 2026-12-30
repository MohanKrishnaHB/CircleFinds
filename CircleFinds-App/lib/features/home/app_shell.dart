import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/config/screenshot_mode.dart';
import '../../core/models/amazon_product.dart';
import '../../core/services/push_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/guest_tab_intro.dart';
import '../auth/login_sheet.dart';
import '../products/add_review/add_review_entry_page.dart';
import '../products/add_review/seek_review_page.dart';
import '../profile/profile_page.dart';
import 'home_page.dart';
import '../../shared/utils/fade_through.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  static final GlobalKey<AppShellState> shellKey = GlobalKey<AppShellState>();

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> with SingleTickerProviderStateMixin {
  int _currentIndex = ScreenshotMode.initialTab;
  String? _pendingAddReviewQuery = ScreenshotMode.addReviewQuery;
  ResolvedProduct? _pendingPrefilledProduct;
  int _addReviewInstanceKey = 0;
  int _homeInstanceKey = 0;

  // The tabs sit side by side in a PageView, so a sideways drag moves the
  // page with the finger and settles on whichever tab it's released
  // toward.
  late final PageController _pageController = PageController(initialPage: _currentIndex);

  // Taps on the bottom nav jump straight to the tab (sliding past the ones
  // between would build each of them) and fade it in with this.
  late final AnimationController _tapFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    value: 1,
  );

  @override
  void initState() {
    super.initState();
    // "I already have an account" on the intro lands here with the login
    // sheet requested.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (context.read<SessionController>().consumeLoginPromptRequest()) {
        showLoginSheet(context, title: 'Log in to CircleFinds');
      }
      // A push that launched the app opens its screen once we're here.
      PushService.instance.flushPendingOpen();
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _tapFade.dispose();
    super.dispose();
  }

  void _jumpToTab(int index) {
    if (index != _currentIndex && _pageController.hasClients) {
      _pageController.jumpToPage(index);
      _tapFade.forward(from: 0);
    }
  }

  /// Switches to the Add-tab and hands it fresh initial data, used when a
  /// button elsewhere in the app (e.g. the seek carousel, the Amazon
  /// fallback CTA) wants to land on the same Add Product page the bottom
  /// tab shows — with the bottom nav visible — instead of pushing a
  /// standalone route on top of the shell. For a guest (e.g. a link shared
  /// into the app) the tab shows its login intro, and the real page picks
  /// the query up after login.
  void openAddReview({String? initialQuery, ResolvedProduct? prefilledProduct}) {
    _jumpToTab(1);
    setState(() {
      _currentIndex = 1;
      _pendingAddReviewQuery = initialQuery;
      _pendingPrefilledProduct = prefilledProduct;
      _addReviewInstanceKey++;
    });
  }

  /// Switches the bottom nav to the given tab. Used for the back arrow on
  /// tab-root pages (Add Review, Ask Review, Profile) — those pages are
  /// never pushed onto a navigator stack, so there's no route to pop;
  /// "back" means returning to the Home tab instead.
  void goToTab(int index) {
    _jumpToTab(index);
    _setCurrentTab(index);
  }

  void _setCurrentTab(int index) => setState(() {
        // Add Review is rebuilt each time it comes back on screen, so the
        // search it was handed (openAddReview) is only for this visit —
        // dropped on leaving, so returning by its tab or a swipe starts clean.
        if (_currentIndex == 1 && index != 1) {
          _pendingAddReviewQuery = null;
          _pendingPrefilledProduct = null;
        }
        _currentIndex = index;
      });

  /// Hands a sideways drag that started inside a page's own swipeable
  /// area (the Profile tab's Reviews/Asks tabs, dragged past their edge)
  /// over to the tab pages, so it pulls the neighbouring tab in with the
  /// finger just like a drag anywhere else.
  Drag dragTabs(DragStartDetails details, VoidCallback onDone) =>
      _pageController.position.drag(details, onDone);

  /// Switches to the Home tab and forces a fresh `HomePage` instance (new
  /// key), so its feed/seeks reload instead of just showing whatever it last
  /// had cached — used after saving a review, so the new one shows up.
  void goToHomeRefreshed() {
    _jumpToTab(0);
    setState(() {
      _currentIndex = 0;
      _homeInstanceKey++;
    });
  }

  @override
  Widget build(BuildContext context) {
    // Logging in from the sheet flips this in place: Home gets a fresh
    // instance (its key includes it) and the guest tab intros give way to
    // the real pages.
    final isGuest = context.select<SessionController, bool>((s) => s.isGuest);
    final pages = [
      HomePage(key: ValueKey((_homeInstanceKey, isGuest))),
      isGuest
          ? const GuestTabIntro.addReview()
          : AddReviewEntryPage(
              key: ValueKey(_addReviewInstanceKey),
              initialQuery: _pendingAddReviewQuery,
              prefilledProduct: _pendingPrefilledProduct,
            ),
      isGuest ? const GuestTabIntro.askReview() : const SeekReviewPage(),
      const ProfilePage(),
    ];

    return Scaffold(
      // Dragging sideways anywhere on a tab page pulls the neighbouring tab
      // in with the finger; horizontal scrollers inside a page
      // (carousels) win the gesture where they are, so they still scroll
      // normally. Each tab is built only while on screen, same as before.
      body: fadeThroughTransition(
        _tapFade,
        PageView(
          controller: _pageController,
          onPageChanged: _setCurrentTab,
          children: pages,
        ),
      ),
      bottomNavigationBar: Container(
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
              currentIndex: _currentIndex,
              onTap: goToTab,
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
      ),
    );
  }
}
