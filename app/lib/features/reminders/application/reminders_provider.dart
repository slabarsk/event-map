import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../events/application/events_providers.dart';
import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';
import '../data/reminder_scheduler.dart';
import '../data/reminder_store.dart';

/// main.dart'ta iOS/Android için yerel bildirim ve SharedPreferences ile
/// override edilir; varsayılanlar (web, testler) bildirim kurmaz.
final reminderSchedulerProvider = Provider<ReminderScheduler>(
  (ref) => NoopReminderScheduler(),
);
final reminderStoreProvider = Provider<ReminderStore>(
  (ref) => MemoryReminderStore(),
);

/// Etkinlik kimliği → hatırlatma anı (UTC). Zamanı geçmiş kayıtlar açılışta
/// temizlenir.
final remindersProvider =
    AsyncNotifierProvider<Reminders, Map<String, DateTime>>(Reminders.new);

class Reminders extends AsyncNotifier<Map<String, DateTime>> {
  ReminderScheduler get _scheduler => ref.read(reminderSchedulerProvider);
  ReminderStore get _store => ref.read(reminderStoreProvider);

  @override
  Future<Map<String, DateTime>> build() async {
    final now = ref.read(clockProvider)();
    final all = await _store.load();
    final active = {
      for (final MapEntry(:key, :value) in all.entries)
        if (value.isAfter(now)) key: value,
    };
    if (active.length != all.length) await _store.save(active);
    return active;
  }

  /// Bildirim izni verilmezse false döner ve hiçbir şey kaydedilmez.
  Future<bool> set(MapEvent event, DateTime at) async {
    if (!await _scheduler.requestPermission()) return false;
    await _scheduler.schedule(
      id: reminderNotificationId(event.id),
      title: event.title,
      body: notificationBody(event),
      at: at,
    );
    final next = {...await future, event.id: at.toUtc()};
    await _store.save(next);
    state = AsyncData(next);
    return true;
  }

  Future<void> remove(String eventId) async {
    final current = await future;
    if (!current.containsKey(eventId)) return;
    await _scheduler.cancel(reminderNotificationId(eventId));
    final next = {...current}..remove(eventId);
    await _store.save(next);
    state = AsyncData(next);
  }

  /// "Cumartesi 20:00 · Kültürpark Açıkhava" — bildirim anından bağımsız,
  /// mutlak tarih.
  static String notificationBody(MapEvent event) {
    final start = DateFormat(
      'd MMMM EEEE HH:mm',
      'tr',
    ).format(EventFormat.toIstanbul(event.startsAt));
    return '$start · ${event.venueName}';
  }
}
