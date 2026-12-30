import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app/theme/app_theme.dart';
import '../config/app_config.dart';

/// The user's Light / Dark / System appearance choice, saved on the device.
/// Keeps [AppTheme.isDark] in step with it (and, for System, with the
/// phone's own setting) and repaints the whole app when it flips.
class ThemeController extends ChangeNotifier with WidgetsBindingObserver {
  ThemeController._(this._mode) {
    WidgetsBinding.instance.addObserver(this);
    AppTheme.isDark = _resolveDark();
  }

  static late final ThemeController instance;

  /// Loads the saved choice before the first frame, so the app never
  /// flashes the wrong theme on launch.
  static Future<void> load() async {
    var mode = ThemeMode.system;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(AppConfig.themeModeKey);
      mode = ThemeMode.values.firstWhere((m) => m.name == saved, orElse: () => ThemeMode.system);
    } catch (_) {}
    instance = ThemeController._(mode);
  }

  ThemeMode _mode;
  ThemeMode get mode => _mode;

  Future<void> setMode(ThemeMode mode) async {
    if (mode == _mode) return;
    _mode = mode;
    _apply();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConfig.themeModeKey, mode.name);
  }

  @override
  void didChangePlatformBrightness() {
    if (_mode == ThemeMode.system) _apply();
  }

  bool _resolveDark() => switch (_mode) {
        ThemeMode.dark => true,
        ThemeMode.light => false,
        ThemeMode.system =>
          WidgetsBinding.instance.platformDispatcher.platformBrightness == Brightness.dark,
      };

  void _apply() {
    final dark = _resolveDark();
    if (dark == AppTheme.isDark) return;
    AppTheme.isDark = dark;
    notifyListeners();
    // AppTheme's colors are read directly by widgets (many of them const),
    // which a new ThemeData alone wouldn't rebuild — so rebuild everything,
    // keeping all state and the navigation stack.
    void rebuild(Element element) {
      element.markNeedsBuild();
      element.visitChildren(rebuild);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
  }
}
