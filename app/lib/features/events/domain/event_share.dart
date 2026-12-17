import 'dart:convert';

import '../../../core/router/app_router.dart';
import 'event.dart';
import 'event_format.dart';

/// Etkinliği takvime eklemek ve paylaşmak için metinler. Saf fonksiyonlar;
/// platforma dokunan kısım `event_actions.dart`'ta.
abstract final class EventShare {
  /// Paylaşılan bağlantıların açıldığı web uygulaması (GitHub Pages).
  static const publicAppUrl = String.fromEnvironment(
    'PUBLIC_APP_URL',
    defaultValue: 'https://slabarsk.github.io/event-map/',
  );

  /// Bitişi bilinmeyen etkinlik takvime iki saatlik eklenir.
  static const defaultDuration = Duration(hours: 2);

  static Uri link(String eventId) =>
      Uri.parse('$publicAppUrl#${Routes.eventPath(eventId)}');

  static DateTime endOf(MapEvent e) {
    final end = e.endsAt;
    return end != null && end.isAfter(e.startsAt)
        ? end
        : e.startsAt.add(defaultDuration);
  }

  /// "Fiyat: 250–450 ₺ (Tahmini)". Tahmini fiyat her zaman etiketlenir.
  static String? priceLine(MapEvent e) {
    if (!EventFormat.showsPrice(e)) return EventFormat.registrationBadge(e);
    final price = EventFormat.price(e);
    return e.priceStatus == PriceStatus.estimated ? '$price (Tahmini)' : price;
  }

  static String location(MapEvent e) => [
    e.venueName,
    if (e.venueAddress case final a? when a.trim().isNotEmpty) a.trim(),
  ].join(', ');

  /// Mesajlaşma uygulamalarında paylaşılan metin.
  static String text(MapEvent e) => [
    e.title,
    EventFormat.fullDate(e.startsAt, endsAt: e.endsAt),
    location(e),
    ?priceLine(e),
    '',
    "Event Map'te aç: ${link(e.id)}",
  ].join('\n');

  /// Takvim notu: kısa açıklama, bilet bağlantısı ve etkinlik sayfası.
  static String calendarNotes(MapEvent e) {
    final description = e.description?.trim() ?? '';
    return [
      if (description.isNotEmpty)
        description.length > 500
            ? '${description.substring(0, 500)}…'
            : description,
      ?priceLine(e),
      if (e.ticketUrl case final t? when t.trim().isNotEmpty) 'Bilet: $t',
      'Event Map: ${link(e.id)}',
    ].join('\n');
  }

  /// Google Takvim'de dolu "etkinlik oluştur" sayfası (her platformda açılır).
  static Uri googleCalendar(MapEvent e) =>
      Uri.https('calendar.google.com', '/calendar/render', {
        'action': 'TEMPLATE',
        'text': e.title,
        'dates': '${_icsTime(e.startsAt)}/${_icsTime(endOf(e))}',
        'location': location(e),
        'details': calendarNotes(e),
        'ctz': 'Europe/Istanbul',
      });

  /// RFC 5545 takvim dosyası (Apple Takvim, Outlook ve diğerleri).
  static String ics(MapEvent e, {required DateTime now}) {
    final lines = [
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//Event Map//TR',
      'CALSCALE:GREGORIAN',
      'METHOD:PUBLISH',
      'BEGIN:VEVENT',
      'UID:${e.id}@event-map',
      'DTSTAMP:${_icsTime(now)}',
      'DTSTART:${_icsTime(e.startsAt)}',
      'DTEND:${_icsTime(endOf(e))}',
      'SUMMARY:${_escape(e.title)}',
      'LOCATION:${_escape(location(e))}',
      'GEO:${e.lat};${e.lng}',
      'DESCRIPTION:${_escape(calendarNotes(e))}',
      'URL:${link(e.id)}',
      'END:VEVENT',
      'END:VCALENDAR',
    ];
    return '${lines.map(_fold).join('\r\n')}\r\n';
  }

  /// Dosya adı: başlıktan, yalnızca güvenli karakterlerle.
  static String icsFileName(MapEvent e) {
    const from = 'çğıöşüÇĞİIÖŞÜâîû';
    const to = 'cgiosucgiiosuaiu';
    final ascii = e.title.split('').map((ch) {
      final i = from.indexOf(ch);
      return i < 0 ? ch : to[i];
    }).join();
    final slug = ascii
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final base = slug.isEmpty ? 'etkinlik' : slug;
    return '${base.length > 40 ? base.substring(0, 40) : base}.ics';
  }

  /// 20261212T170000Z
  static String _icsTime(DateTime t) {
    final u = t.toUtc();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${u.year.toString().padLeft(4, '0')}${two(u.month)}${two(u.day)}'
        'T${two(u.hour)}${two(u.minute)}${two(u.second)}Z';
  }

  static String _escape(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll(';', r'\;')
      .replaceAll(',', r'\,')
      .replaceAll(RegExp(r'\r\n|\r|\n'), r'\n');

  /// 75 baytı aşan satır, UTF-8 karakteri bölmeden katlanır.
  static String _fold(String line) {
    if (utf8.encode(line).length <= 75) return line;
    final out = StringBuffer();
    var bytes = 0;
    for (final rune in line.runes) {
      final ch = String.fromCharCode(rune);
      final size = utf8.encode(ch).length;
      if (bytes + size > 75) {
        out.write('\r\n ');
        bytes = 1; // devam satırı boşlukla başlar
      }
      out.write(ch);
      bytes += size;
    }
    return out.toString();
  }
}
