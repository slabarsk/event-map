import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';

/// Hatırlatıcı zamanı kuralları. Tüm saatler İstanbul saatiyle gösterilir ve
/// seçilir; saklanan değer UTC'dir.
abstract final class ReminderTiming {
  /// Önerilen hatırlatma: etkinlikten bu kadar önce.
  static const lead = Duration(hours: 2);

  /// Etkinliğe bundan az kaldıysa hatırlatıcı önerilmez.
  static const minimumNotice = Duration(minutes: 15);

  /// Seçilebilecek en erken an: şimdiden bu kadar sonra.
  static const minimumDelay = Duration(minutes: 5);

  /// Saat çarkı bu aralıkla döner.
  static const minuteStep = 5;

  /// Gün seçicide etkinlik gününden en fazla bu kadar gün önce gösterilir.
  static const maxDaysBefore = 6;

  static bool canRemind(MapEvent event, DateTime now) =>
      event.startsAt.difference(now) >= minimumNotice;

  /// Etkinlikten 2 saat önce; o an geçtiyse en erken uygun an. Dakikalar saat
  /// çarkıyla uyumlu olsun diye 5'in katına yuvarlanır.
  static DateTime suggest(MapEvent event, DateTime now) {
    final ideal = event.startsAt.subtract(lead);
    final earliest = roundUp(now.add(minimumDelay));
    return ideal.isBefore(earliest) ? earliest : roundDown(ideal);
  }

  /// Geçerliyse null, değilse ekranda gösterilecek mesaj.
  static String? validate(DateTime at, MapEvent event, DateTime now) {
    if (!at.isAfter(now)) return 'Geçmiş bir zaman seçemezsin.';
    if (at.isAfter(event.startsAt)) {
      return 'Hatırlatma etkinlik başlamadan önce olmalı.';
    }
    return null;
  }

  /// Gün seçicideki günler (İstanbul gün başları, UTC): bugünden ya da
  /// etkinlikten bir hafta önceden başlayıp etkinlik gününe kadar.
  static List<DateTime> days(MapEvent event, DateTime now) {
    final today = EventFormat.istanbulDayStart(now);
    final eventDay = EventFormat.istanbulDayStart(event.startsAt);
    final weekBefore = eventDay.subtract(const Duration(days: maxDaysBefore));
    var day = weekBefore.isAfter(today) ? weekBefore : today;
    final days = <DateTime>[];
    while (!day.isAfter(eventDay)) {
      days.add(day);
      day = day.add(const Duration(days: 1));
    }
    return days;
  }

  /// İstanbul günü + İstanbul saat/dakikası → UTC an.
  static DateTime combine(DateTime istanbulDayStart, int hour, int minute) =>
      istanbulDayStart.add(Duration(hours: hour, minutes: minute));

  /// "Etkinlikten 2 saat önce", "1 gün 3 saat önce", "45 dakika önce".
  static String leadLabel(DateTime at, MapEvent event) {
    final diff = event.startsAt.difference(at);
    if (diff.isNegative) return 'Etkinlik başladıktan sonra';
    final days = diff.inDays;
    final hours = diff.inHours % 24;
    final minutes = diff.inMinutes % 60;
    final parts = [
      if (days > 0) '$days gün',
      if (hours > 0) '$hours saat',
      if (minutes > 0 && days == 0) '$minutes dakika',
    ];
    if (parts.isEmpty) return 'Etkinlik başlarken';
    return 'Etkinlikten ${parts.join(' ')} önce';
  }

  static DateTime roundUp(DateTime t) {
    final down = roundDown(t);
    return down == t ? t : down.add(const Duration(minutes: minuteStep));
  }

  static DateTime roundDown(DateTime t) {
    final utc = t.toUtc();
    return DateTime.utc(
      utc.year,
      utc.month,
      utc.day,
      utc.hour,
      utc.minute - utc.minute % minuteStep,
    );
  }
}
