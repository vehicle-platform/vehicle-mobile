import 'package:shared_preferences/shared_preferences.dart';

/// The "Launch quote" switch: whether the intro screen shows at app start
/// (D-152). Default on; an unreadable store also means on.
class LaunchQuotePref {
  const LaunchQuotePref();

  static const String key = 'settings.launch_quote';

  Future<bool> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> save(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }
}
