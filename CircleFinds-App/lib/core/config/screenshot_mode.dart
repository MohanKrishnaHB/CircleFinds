import 'dart:io';

/// Store-screenshot mode, compiled in only with
/// `--dart-define=SCREENSHOT_MODE=true` (a constant, so every check below
/// is tree-shaken out of normal builds).
///
/// While on, the app talks to the production server, replaces everything
/// personal in API responses (names, usernames, phone numbers, profile
/// photos) with made-up stand-ins, skips the one-time tours, and opens
/// straight to the page named in the app's `tmp/screenshot_page` file —
/// written from the Mac into the simulator's app container
/// (`xcrun simctl get_app_container <device> <bundle id> data`).
class ScreenshotMode {
  const ScreenshotMode._();

  static const enabled = bool.fromEnvironment('SCREENSHOT_MODE');

  /// `home`, `product`, `add_review`, `add_review:<search>`, `ask_review`,
  /// `ask_review:<search>`, `search:<search>`, `profile`, `friend_profile`
  /// or `seek_requests`.
  static String page = '';

  static Future<void> load() async {
    if (!enabled) return;
    final file = File('${Directory.systemTemp.path}/screenshot_page');
    page = file.existsSync() ? file.readAsStringSync().trim() : '';
  }

  /// The bottom tab the page lives on.
  static int get initialTab => switch (page.split(':').first) {
        'add_review' => 1,
        'ask_review' => 2,
        'profile' => 3,
        _ => 0,
      };

  /// The search to run on the [name] page, if the page names one
  /// (`<name>:<search>`).
  static String? queryFor(String name) =>
      enabled && page.startsWith('$name:') ? page.substring(name.length + 1) : null;

  static String? get addReviewQuery => queryFor('add_review');

  static const _firstNames = [
    'Priya', 'Arjun', 'Ananya', 'Rohan', 'Kavya', 'Vikram', 'Sneha', 'Aditya',
    'Meera', 'Karan', 'Isha', 'Rahul', 'Neha', 'Siddharth', 'Riya', 'Aarav',
    'Divya', 'Nikhil', 'Pooja', 'Varun', 'Tanvi', 'Harsh', 'Shreya', 'Kabir',
    'Aisha', 'Dev', 'Nisha', 'Manav', 'Simran', 'Yash', 'Tara', 'Ishaan',
    'Lakshmi', 'Omkar', 'Swati', 'Gaurav', 'Anika', 'Raghav', 'Zoya', 'Vivek',
  ];
  static const _lastNames = [
    'Sharma', 'Nair', 'Mehta', 'Iyer', 'Rao', 'Kapoor', 'Reddy', 'Menon',
    'Verma', 'Gupta', 'Malhotra', 'Joshi', 'Kulkarni', 'Pillai', 'Das', 'Banerjee',
    'Bhat', 'Chopra', 'Desai', 'Agarwal', 'Saxena', 'Shetty', 'Naidu', 'Bose',
    'Kaur', 'Sinha', 'Patil', 'Krishnan', 'Mishra', 'Hegde',
  ];

  /// Each username key, with the name key beside it in the same object.
  static const _handleNames = {
    'user_name': 'first_name',
    'owner_user_name': 'owner_name',
    'seeker_user_name': 'seeker_display_name',
    'via_user_name': 'via_user_display_name',
    'actor_user_name': 'actor_name',
    'username': 'first_name',
  };
  static const _fullNameKeys = {
    'owner_name', 'seeking_name', 'seeker_display_name', 'via_user_display_name',
    'reviewer_name', 'actor_name',
  };

  /// Products left out of every list: user-added items whose title or
  /// photo is itself personal (a person's name and picture).
  static const _hiddenProductTitles = {'ravi'};

  // Each real value always gets the same stand-in, so one person keeps one
  // made-up identity across every screen.
  static final _first = <String, String>{};
  static final _last = <String, String>{};
  static final _handles = <String, String>{};

  /// A stand-in from [pool] chosen by a fixed hash of [real] alone, so a
  /// person gets the same one on every launch (each screenshot is its own
  /// launch), whatever else loaded first.
  static String _pick(Map<String, String> seen, String real, List<String> pool) =>
      seen.putIfAbsent(real, () {
        var hash = 0x811c9dc5;
        for (final unit in real.codeUnits) {
          hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
        }
        return pool[hash % pool.length];
      });

  static String _fakeFirst(String real) => _pick(_first, real.trim().toLowerCase(), _firstNames);
  static String _fakeLast(String real) => _pick(_last, real.trim().toLowerCase(), _lastNames);

  static String _fakeFullName(String real) {
    final parts = real.trim().split(RegExp(r'\s+'));
    if (parts.length == 1) return _fakeFirst(parts.first);
    return '${_fakeFirst(parts.first)} ${_fakeLast(parts.skip(1).join(' '))}';
  }

  /// A stand-in username: built from the stand-in for [name] (the real
  /// name shown beside it) when there is one, so "Priya Sharma" always goes
  /// with "@priya.sharma"; otherwise a fixed one per real username.
  static String _fakeHandle(String real, String? name) {
    if (name != null && name.trim().isNotEmpty) {
      return _fakeFullName(name).toLowerCase().replaceAll(' ', '.');
    }
    return _pick(_handles, real.toLowerCase(), [
      for (final first in _firstNames) '${first.toLowerCase()}.finds',
    ]);
  }

  static bool _hidden(dynamic item) =>
      item is Map<String, dynamic> &&
      [item['title'], item['product_title'], item['matched_product_title']]
          .any((t) => t is String && _hiddenProductTitles.contains(t.trim().toLowerCase()));

  /// [json] with every personal field swapped for a stand-in.
  static dynamic anonymize(dynamic json) {
    if (!enabled) return json;
    if (json is List) return [for (final item in json) if (!_hidden(item)) anonymize(item)];
    if (json is! Map<String, dynamic>) return json;
    return {
      for (final MapEntry(:key, :value) in json.entries) key: _field(json, key, value),
    };
  }

  static dynamic _field(Map<String, dynamic> json, String key, dynamic value) {
    if (value is! String || value.isEmpty) return anonymize(value);
    if (key == 'first_name') return _fakeFirst(value);
    if (key == 'last_name') return _fakeLast(value);
    if (_fullNameKeys.contains(key)) return _fakeFullName(value);
    if (_handleNames.containsKey(key)) {
      final first = json['first_name'];
      if (_handleNames[key] == 'first_name' && first is String && first.trim().isNotEmpty) {
        // The same stand-ins the first/last name fields get.
        final last = json['last_name'];
        return [
          _fakeFirst(first),
          if (last is String && last.trim().isNotEmpty) _fakeLast(last),
        ].join('.').toLowerCase();
      }
      final name = json[_handleNames[key]];
      return _fakeHandle(value, name is String ? name : null);
    }
    if (key == 'phone_number' || key == 'phone') return '+91 98765 43210';
    if (key.endsWith('profile_photo')) return '';
    return value;
  }
}
