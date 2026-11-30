import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Cihazda zamanlanmış bildirim kurar ve iptal eder.
abstract class ReminderScheduler {
  /// İzin verildiyse (ya da gerekmiyorsa) true.
  Future<bool> requestPermission();

  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  });

  Future<void> cancel(int id);

  /// Bekleyen tüm hatırlatıcılar (hesaptan yeniden kurulmadan önce).
  Future<void> cancelPending();

  /// Bekleyen ve gösterilmiş tüm bildirimler (çıkışta; önceki kullanıcının
  /// etkinlik adları ekranda kalmasın).
  Future<void> clear();
}

/// Bildirim kimliği: etkinlik kimliğinden kararlı 31 bitlik FNV-1a özeti.
/// (`String.hashCode` çalıştırmalar arasında aynı kalmayabilir.)
int reminderNotificationId(String eventId) {
  var hash = 0x811c9dc5;
  for (final unit in eventId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash & 0x7fffffff;
}

/// iOS ve Android: flutter_local_notifications.
class LocalReminderScheduler implements ReminderScheduler {
  LocalReminderScheduler._(this._plugin);
  final FlutterLocalNotificationsPlugin _plugin;

  static Future<LocalReminderScheduler> create() async {
    tz_data.initializeTimeZones();
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // İzin, kullanıcı ilk hatırlatıcıyı kurarken istenir.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    return LocalReminderScheduler._(plugin);
  }

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'event_reminders',
      'Etkinlik hatırlatmaları',
      channelDescription: 'Kaydettiğin etkinlikler için kurduğun hatırlatmalar',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<bool> requestPermission() async {
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      return await ios.requestPermissions(alert: true, sound: true) ?? false;
    }
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    // Android 13 öncesinde izin gerekmez; null döner.
    return await android?.requestNotificationsPermission() ?? true;
  }

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) => _plugin.zonedSchedule(
    id: id,
    title: title,
    body: body,
    // Mutlak an; saat dilimi yalnızca gösterim için önemli.
    scheduledDate: tz.TZDateTime.from(at.toUtc(), tz.UTC),
    notificationDetails: _details,
    // Kesin alarm izni istemeden; birkaç dakikalık sapma kabul edilebilir.
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
  );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> cancelPending() => _plugin.cancelAllPendingNotifications();

  @override
  Future<void> clear() => _plugin.cancelAll();
}

/// Web ve testler: bildirim kurulmaz, izin her zaman var sayılır.
class NoopReminderScheduler implements ReminderScheduler {
  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async {}

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelPending() async {}

  @override
  Future<void> clear() async {}
}
