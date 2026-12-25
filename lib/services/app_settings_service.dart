import 'package:shared_preferences/shared_preferences.dart';

/// Small local device preferences — nothing here is synced to the backend.
/// They go when the person signs out.
class AppSettingsService {
  static const _autoTriggerKey = 'auto_trigger_sos_on_launch';

  Future<bool> getAutoTriggerOnLaunch() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_autoTriggerKey) ?? false;
  }

  Future<void> setAutoTriggerOnLaunch(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoTriggerKey, value);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_autoTriggerKey);
  }
}

final appSettingsService = AppSettingsService();
