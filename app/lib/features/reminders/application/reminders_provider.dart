import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../auth/application/auth_controller.dart';
import '../../events/application/events_providers.dart';
import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';
import '../../saved/application/saved_providers.dart';
import '../../saved/data/saved_events_repository.dart';
import '../data/reminder_scheduler.dart';

/// main.dart'ta iOS/Android için yerel bildirimle override edilir; varsayılan
/// (web, testler) bildirim kurmaz.
final reminderSchedulerProvider = Provider<ReminderScheduler>(
  (ref) => NoopReminderScheduler(),
);

/// Hesaptaki hatırlatıcılar: etkinlik kimliği → hatırlatma anı (UTC).
///
/// Kaynak kayıt hesaptadır (`saved_events.remind_at`); bildirim cihazda
/// yerel olarak kurulur. Giriş yapılınca hesaptakiler bu cihazda yeniden
/// kurulur, çıkışta hepsi iptal edilir. Uygulama kökünde dinlendiği için
/// oturum değişimini her zaman yakalar.
final remindersProvider =
    AsyncNotifierProvider<Reminders, Map<String, DateTime>>(Reminders.new);

class Reminders extends AsyncNotifier<Map<String, DateTime>> {
  ReminderScheduler get _scheduler => ref.read(reminderSchedulerProvider);
  SavedEventsRepository get _repo => ref.read(savedEventsRepositoryProvider);

  @override
  Future<Map<String, DateTime>> build() async {
    // Yalnızca kullanıcı değişince yeniden kurulur; profil güncellemesi değil.
    final uid = await ref.watch(
      authControllerProvider.selectAsync((user) => user?.id),
    );
    if (uid == null) {
      // Çıkış: önceki kullanıcının hatırlatıcıları bu cihazda çalmasın.
      await _scheduler.clear();
      return {};
    }

    final now = ref.read(clockProvider)();
    final upcoming = {
      for (final MapEntry(:key, :value) in (await _repo.reminders()).entries)
        if (value.isAfter(now)) key: value,
    };
    final events = upcoming.isEmpty ? const <MapEvent>[] : await _repo.list();

    // Hesap okunabildiyse cihazdakiler hesapla eşitlenir. Okunamazsa (ör.
    // çevrimdışı) yukarıda hata fırlar ve kurulu bildirimlere dokunulmaz.
    await _scheduler.cancelPending();
    for (final event in events) {
      final at = upcoming[event.id];
      if (at != null) await _schedule(event, at);
    }
    return upcoming;
  }

  /// Bildirim izni verilmezse false döner ve hiçbir şey kaydedilmez.
  Future<bool> set(MapEvent event, DateTime at) async {
    if (!await _scheduler.requestPermission()) return false;
    // Önce hesap: kaydedilemezse cihazda da kurulmaz.
    await _repo.setReminder(event.id, at);
    await _schedule(event, at);
    state = AsyncData({...?state.value, event.id: at.toUtc()});
    return true;
  }

  /// Hatırlatıcıyı hesaptan ve cihazdan kaldırır.
  Future<void> remove(String eventId) async {
    await _repo.setReminder(eventId, null);
    await forget(eventId);
  }

  /// Yalnızca cihazdan: kayıttan çıkarılan etkinlikte hesaptaki satır zaten
  /// silinmiştir.
  Future<void> forget(String eventId) async {
    await _scheduler.cancel(reminderNotificationId(eventId));
    final current = state.value;
    if (current != null && current.containsKey(eventId)) {
      state = AsyncData({...current}..remove(eventId));
    }
  }

  Future<void> _schedule(MapEvent event, DateTime at) => _scheduler.schedule(
    id: reminderNotificationId(event.id),
    title: event.title,
    body: notificationBody(event),
    at: at,
  );

  /// "28 Kasım Cumartesi 20:00 · Kültürpark" — bildirim anından bağımsız,
  /// mutlak tarih.
  static String notificationBody(MapEvent event) {
    final start = DateFormat(
      'd MMMM EEEE HH:mm',
      'tr',
    ).format(EventFormat.toIstanbul(event.startsAt));
    return '$start · ${event.venueName}';
  }
}
