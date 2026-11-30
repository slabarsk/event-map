import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Etkinlik kimliği → hatırlatma anı (UTC). Hatırlatıcılar yerel bildirim
/// olduğu için cihazda saklanır; sunucuya gönderilmez.
abstract class ReminderStore {
  Future<Map<String, DateTime>> load();
  Future<void> save(Map<String, DateTime> reminders);
}

class SharedPrefsReminderStore implements ReminderStore {
  SharedPrefsReminderStore(this._prefs);
  final SharedPreferences _prefs;
  static const _key = 'event_reminders.v1';

  @override
  Future<Map<String, DateTime>> load() async {
    final raw = _prefs.getString(_key);
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final MapEntry(:key, :value) in map.entries)
          key: DateTime.parse(value as String).toUtc(),
      };
    } on FormatException {
      return {};
    }
  }

  @override
  Future<void> save(Map<String, DateTime> reminders) => _prefs.setString(
    _key,
    jsonEncode({
      for (final MapEntry(:key, :value) in reminders.entries)
        key: value.toUtc().toIso8601String(),
    }),
  );
}

/// Testler ve web için bellek içi.
class MemoryReminderStore implements ReminderStore {
  Map<String, DateTime> _data = {};

  @override
  Future<Map<String, DateTime>> load() async => {..._data};

  @override
  Future<void> save(Map<String, DateTime> reminders) async =>
      _data = {...reminders};
}
