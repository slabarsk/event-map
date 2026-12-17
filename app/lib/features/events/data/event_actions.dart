import 'dart:convert';

import 'package:add_2_calendar/add_2_calendar.dart' as cal;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/download/file_download.dart';
import '../domain/event.dart';
import '../domain/event_share.dart';

/// Etkinliği takvime ekleme ve paylaşma; platforma dokunan kısım.
abstract class EventActions {
  /// Telefonun takvim uygulaması var mı (iOS, Android). Web'de yok.
  bool get hasDeviceCalendar;

  /// Takvim uygulamasında dolu "yeni etkinlik" ekranını açar. Kaydetmek
  /// kullanıcının elinde; uygulama takvimi okumaz. Ekran açılamazsa false;
  /// kullanıcının vazgeçmesi hata sayılmaz.
  Future<bool> addToDeviceCalendar(MapEvent event);

  /// Sistemin paylaşım sayfası. Tarayıcı desteklemiyorsa false.
  Future<bool> share(String text, {required String subject});

  /// `.ics` dosyası: web'de indirilir, mobilde paylaşım sayfası açılır.
  /// Kaydedilemezse false.
  Future<bool> saveIcs(String ics, {required String fileName});

  /// Panoya kopyalar; tarayıcı izin vermezse false.
  Future<bool> copy(String text);
}

class DeviceEventActions implements EventActions {
  @override
  bool get hasDeviceCalendar =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<bool> addToDeviceCalendar(MapEvent event) async {
    try {
      final opened = await cal.Add2Calendar.addEvent2Cal(
        cal.Event(
          title: event.title,
          description: EventShare.calendarNotes(event),
          location: EventShare.location(event),
          startDate: event.startsAt,
          endDate: EventShare.endOf(event),
          timeZone: 'Europe/Istanbul',
          iosParams: cal.IOSParams(url: EventShare.link(event.id).toString()),
        ),
      );
      // iOS kullanıcı kaydetmeden kapatınca da false döner; bu bir hata
      // değil. Android'de false, takvim uygulaması açılamadı demek.
      return opened || defaultTargetPlatform == TargetPlatform.iOS;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> share(String text, {required String subject}) async {
    try {
      // Web'de Web Share API yoksa e-posta açmak yerine hata verir; ekran
      // bağlantıyı panoya kopyalar.
      await SharePlus.instance.share(
        ShareParams(text: text, subject: subject, mailToFallbackEnabled: false),
      );
      return true;
    } catch (_) {
      // Web Share API olmayan tarayıcıda share_plus JS hatası (Error) atar;
      // bu yüzden yalnızca Exception yakalanmaz.
      return false;
    }
  }

  @override
  Future<bool> saveIcs(String ics, {required String fileName}) async {
    final bytes = utf8.encode(ics);
    if (kIsWeb) {
      return downloadFile(bytes, fileName: fileName, mimeType: 'text/calendar');
    }
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(bytes, mimeType: 'text/calendar', name: fileName),
          ],
          fileNameOverrides: [fileName],
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Testlerde sahte bir uygulamayla override edilir.
final eventActionsProvider = Provider<EventActions>(
  (ref) => DeviceEventActions(),
);
