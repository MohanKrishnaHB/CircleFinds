import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../app/theme/app_theme.dart';
import '../../core/models/public_user.dart';
import '../../core/models/remote_config.dart';
import '../../core/services/contact_sync_service.dart';
import '../../core/state/session_controller.dart';
import '../../shared/widgets/onboarding_progress_bar.dart';
import '../products/add_review/add_review_entry_page.dart';
import '../../shared/widgets/in_contacts_label.dart';
import '../../shared/widgets/state_swap.dart';
import '../../shared/widgets/skeleton.dart';

/// Onboarding step between username selection and the first review: search
/// for or browse suggested people to follow so the feed has content on
/// first launch. Mandatory (must follow at least the backend-configured
/// `AppConfig.min_follows_to_continue_onboarding` people) — reached either
/// via a live push from RegisterPage, or directly as the app's root screen
/// (see app.dart's `_buildHome`) when resuming onboarding after the app
/// was closed before this step was completed.
class FollowSuggestionsPage extends StatefulWidget {
  const FollowSuggestionsPage({super.key});

  @override
  State<FollowSuggestionsPage> createState() => _FollowSuggestionsPageState();
}

class _FollowSuggestionsPageState extends State<FollowSuggestionsPage> {
  // Backend-configurable (AppConfig.min_follows_to_continue_onboarding) —
  // starts at the fallback and is replaced once fetched, so the button's
  // gating and the on-screen message never disagree.
  int _minFollowsToContinue = RemoteAppConfig.fallback.minFollowsToContinueOnboarding;

  final _query = TextEditingController();
  final _scrollController = ScrollController();
  Timer? _searchDebounce;

  // The ranked "people you may know" picks, shown first while browsing.
  List<PublicUser> _suggestions = [];
  bool _suggestionsLoading = true;

  // Everyone else, a page at a time from /users/search/ — with an empty
  // query that's every user, so browsing (below the suggestions) and
  // searching share one paginated list. [_activeQuery] is what it belongs to.
  static const _pageSize = 20;
  String _activeQuery = '';
  List<PublicUser> _pagedUsers = [];
  int _page = 0;
  bool _hasMore = false;
  bool _pageLoading = true;
  bool _loadingMore = false;

  bool get _searching => _activeQuery.isNotEmpty;

  // followUser's returned status ('pending'/'accepted') drives each row's
  // button label; _followedIds tracks who's been followed this session,
  // accumulating across both the suggestions list and search results
  // without resetting when switching between them.
  final Set<int> _followedIds = {};
  final Map<int, String> _followStatuses = {};
  final Set<int> _busyIds = {};

  static const _contactSyncService = ContactSyncService();
  bool _contactsSynced = false;
  bool _contactsExpanded = false;
  bool _contactsSyncing = false;
  List<PublicUser> _contactMatches = [];

  @override
  void initState() {
    super.initState();
    final session = context.read<SessionController>();
    session.apiService.getSuggestedUsers(session.token, limit: 20).then((users) {
      if (!mounted) return;
      setState(() {
        _suggestions = users;
        _suggestionsLoading = false;
      });
    });
    _loadUsers('', page: 0);
    _scrollController.addListener(_onScroll);
    // Refreshes followingOrRequestedCount from the server — without this,
    // coming back to this step after already completing it (e.g. via the
    // back button from a later onboarding step) could show it as
    // incomplete again, going by a stale snapshot instead of reality.
    session.loadCurrentUser();
    session.getRemoteConfig().then((config) {
      if (!mounted) return;
      setState(() => _minFollowsToContinue = config.minFollowsToContinueOnboarding);
    });
    // If contacts access was already granted (e.g. from a previous session),
    // populate the dropdown quietly — no OS dialog appears either way. We no
    // longer auto-request the permission when it's merely undecided; that's
    // now only triggered by an explicit tap on the "Sync" row below.
    _contactSyncService.status().then((status) {
      if (!mounted) return;
      if (status.isGranted) _syncContacts();
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _query.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers(String query, {required int page}) async {
    final session = context.read<SessionController>();
    setState(() {
      _activeQuery = query;
      if (page == 0) {
        _pageLoading = true;
        _pagedUsers = [];
        _hasMore = false;
      } else {
        _loadingMore = true;
      }
    });
    final results = await session.apiService.searchUsers(
      session.token,
      query,
      pageNumber: page,
      pageSize: _pageSize,
    );
    // A newer query (typed or cleared meanwhile) owns the list now.
    if (!mounted || query != _activeQuery) return;
    setState(() {
      _pageLoading = false;
      _loadingMore = false;
      _page = page;
      _pagedUsers = page == 0 ? results : [..._pagedUsers, ...results];
      _hasMore = results.length >= _pageSize;
    });
  }

  void _onScroll() {
    final position = _scrollController.position;
    if (position.pixels < position.maxScrollExtent - 300) return;
    if (_pageLoading || _loadingMore || !_hasMore) return;
    _loadUsers(_activeQuery, page: _page + 1);
  }

  void _onQueryChanged(String text) {
    setState(() {}); // redraw the clear ("x") icon
    _searchDebounce?.cancel();
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      if (_activeQuery.isNotEmpty) _loadUsers('', page: 0);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (trimmed != _activeQuery) _loadUsers(trimmed, page: 0);
    });
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    setState(() => _query.clear());
    if (_activeQuery.isNotEmpty) _loadUsers('', page: 0);
  }

  Future<void> _follow(PublicUser user) async {
    final session = context.read<SessionController>();
    setState(() => _busyIds.add(user.id));
    final status = await session.apiService.followUser(session.token, user.id);
    if (!mounted) return;
    setState(() {
      _busyIds.remove(user.id);
      if (status != null) {
        _followedIds.add(user.id);
        _followStatuses[user.id] = status;
      }
    });
  }

  Future<void> _syncContacts() async {
    final session = context.read<SessionController>();
    setState(() => _contactsSyncing = true);
    final matches = await _contactSyncService.requestAndSync(context, session);
    if (!mounted) return;
    setState(() {
      _contactsSyncing = false;
      if (matches != null) {
        _contactsSynced = true;
        _contactMatches = matches;
        _contactsExpanded = true;
      }
    });
  }

  void _goToAddReview() {
    // A regular push (not pushReplacement) — keeps this page on the stack so
    // the next onboarding step's back button can return here if the user
    // wants to follow more people first. The eventual "finish onboarding"
    // step clears the whole stack anyway, so this doesn't leave anything
    // dangling.
    Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => const AddReviewEntryPage(onboarding: true)),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Resumption-aware: a user who already has follows (or sent requests —
    // a private account's acceptance isn't up to them) shouldn't have to
    // follow that many more again. Watches (not read) so the initState
    // refresh above — or anything else that updates the profile — is
    // reflected immediately rather than needing a local setState to show.
    final alreadyFollowing = context.watch<SessionController>().user?.followingOrRequestedCount ?? 0;
    final canContinue = (alreadyFollowing + _followedIds.length) >= _minFollowsToContinue;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: AppTheme.rootTitleSpacing,
        title: const Text('Find people to follow'),
        bottom: const OnboardingProgressBar(step: 1, totalSteps: 3),
      ),
      body: GestureDetector(
        onTap: () => FocusScope.of(context).unfocus(),
        behavior: HitTestBehavior.opaque,
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _query,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Search people by username or name',
                          hintStyle: const TextStyle(fontSize: 14),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          prefixIcon: const Icon(Icons.search, size: 20),
                          suffixIcon: _query.text.isNotEmpty
                              ? IconButton(icon: const Icon(Icons.clear, size: 20), onPressed: _clearSearch)
                              : null,
                        ),
                        onChanged: _onQueryChanged,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Follow at least $_minFollowsToContinue '
                        '${_minFollowsToContinue == 1 ? 'person' : 'people'} to continue.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppTheme.secondaryText,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(child: _buildList()),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, AppTheme.bottomActionsInset),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: canContinue ? _goToAddReview : null,
                        child: const Text('Next'),
                      ),
                    ),
                    TextButton(
                      onPressed: _goToAddReview,
                      child: const Text('Follow Later'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFollowRow(PublicUser user) => _FollowRow(
        user: user,
        followStatus: _followStatuses[user.id] ?? user.followStatus,
        busy: _busyIds.contains(user.id),
        onFollow: () => _follow(user),
      );

  Widget _buildSyncRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppTheme.secondaryBackground,
            child: Icon(Icons.contacts_outlined, color: AppTheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Find which of your friends use this app',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText,
                  ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            height: 32,
            child: FilledButton(
              style: FilledButton.styleFrom(padding: EdgeInsets.zero, textStyle: const TextStyle(fontSize: 12)),
              onPressed: _contactsSyncing ? null : _syncContacts,
              child: _contactsSyncing
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Text('Find'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactsDropdownHeader() {
    return InkWell(
      onTap: () => setState(() => _contactsExpanded = !_contactsExpanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            const Icon(Icons.contacts_outlined, color: AppTheme.primary, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'People from your contacts',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText,
                    ),
              ),
            ),
            Icon(
              _contactsExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              color: AppTheme.secondaryText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    // The sync row/dropdown and the ranked suggestions only make sense on
    // the default browse list, not filtered search results.
    final showContactsSection = !_searching;
    final expandedMatches = (showContactsSection && _contactsSynced && _contactsExpanded)
        ? _contactMatches
        : const <PublicUser>[];
    final leadingCount = showContactsSection ? 1 + expandedMatches.length : 0;

    if (_pageLoading || (!_searching && _suggestionsLoading)) {
      return const PersonListSkeleton();
    }

    // Once contacts are synced, those matches live only in the dedicated
    // contacts dropdown above — strip them out of the main list (whether or
    // not the dropdown is currently expanded) so nobody shows up twice. Same
    // for the suggestions, which the all-users pages repeat further down.
    final shownIds = <int>{
      if (showContactsSection && _contactsSynced) ..._contactMatches.map((u) => u.id),
    };
    final users = <PublicUser>[];
    for (final user in [if (!_searching) ..._suggestions, ..._pagedUsers]) {
      if (shownIds.add(user.id)) users.add(user);
    }

    if (users.isEmpty && leadingCount == 0) {
      return Center(
        child: Text(
          _searching ? 'No matching people found.' : 'No suggestions right now.',
          style: TextStyle(color: AppTheme.secondaryText),
        ),
      );
    }
    return ListView.separated(
      controller: _scrollController,
      itemCount: leadingCount + users.length + (_loadingMore ? 1 : 0),
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        if (showContactsSection) {
          if (index == 0) {
            return _contactsSynced ? _buildContactsDropdownHeader() : _buildSyncRow();
          }
          if (index <= expandedMatches.length) {
            return _buildFollowRow(expandedMatches[index - 1]);
          }
        }
        final userIndex = index - leadingCount;
        if (userIndex < users.length) return _buildFollowRow(users[userIndex]);
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          ),
        );
      },
    );
  }
}

class _FollowRow extends StatelessWidget {
  const _FollowRow({
    required this.user,
    required this.followStatus,
    required this.busy,
    required this.onFollow,
  });

  final PublicUser user;
  /// null = not followed, 'pending' = request sent, 'accepted' = following —
  /// either from the server (list already reflects a prior follow) or from
  /// this session's own followUser call.
  final String? followStatus;
  final bool busy;
  final VoidCallback onFollow;

  @override
  Widget build(BuildContext context) {
    final showFollowing = followStatus != null;
    final requested = followStatus == 'pending';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundImage:
                user.profilePhoto.isNotEmpty ? NetworkImage(user.profilePhoto) : null,
            child: user.profilePhoto.isEmpty ? const Icon(Icons.person) : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primaryText,
                      ),
                ),
                Text(
                  '@${user.userName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: AppTheme.secondaryText),
                ),
                if (user.inContacts) ...[
                  const SizedBox(height: 2),
                  const InContactsLabel(),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 96,
            height: 32,
            child: StateSwap(
              stateKey: (showFollowing, requested, busy),
              child: showFollowing
                  ? OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: null,
                      child: Text(requested ? 'Requested' : 'Following'),
                    )
                  : FilledButton(
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        textStyle: const TextStyle(fontSize: 12),
                      ),
                      onPressed: busy ? null : onFollow,
                      child: busy
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : Text(user.followsMe ? 'Follow Back' : 'Follow'),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
