import 'dart:convert';

import 'package:event_map/core/links.dart';
import 'package:event_map/core/router/app_router.dart';
import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/events/data/event_actions.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/data/demo_events_repository.dart';
import 'package:event_map/features/events/data/events_repository.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/events/domain/event_detail.dart';
import 'package:event_map/features/events/domain/event_format.dart';
import 'package:event_map/features/events/domain/event_share.dart';
import 'package:event_map/features/events/presentation/event_detail_screen.dart';
import 'package:event_map/features/events/presentation/venue_events_sheet.dart';
import 'package:event_map/features/saved/application/saved_providers.dart';
import 'package:event_map/features/saved/data/saved_events_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 12, 4, 9); // 12:00 İstanbul

/// `event_detail` RPC'sinin gerçek çıktısı (pgTAP ile aynı veritabanında
/// `row_to_json` ile alındı): events_near satırı + `sources`.
const _rpcRow = <String, dynamic>{
  'id': '50000000-0000-0000-0000-000000000001',
  'title': 'Fixture Konser',
  'description': 'Açıklama',
  'starts_at': '2026-12-12T17:00:00+00:00',
  'ends_at': '2026-12-12T19:00:00+00:00',
  'category': 'concert',
  'price_min': 250.00,
  'price_max': 450.00,
  'price_status': 'listed',
  'price_source_url': null,
  'image_url': 'https://example.org/a.jpg',
  'ticket_url': 'https://example.org/bilet',
  'venue_id': '30cb0bb3-9ba0-4b10-bbcc-e9cbb6f564ed',
  'venue_name': 'Fixture Sahnesi',
  'venue_address': 'Konak/İzmir',
  'lat': 38.423,
  'lng': 27.1387,
  'distance_m': null,
  'source_count': 1,
  'requires_registration': false,
  'sources': [
    {'url': 'https://biletinial.example/1', 'name': 'Biletinial'},
  ],
};

MapEvent _event({
  String id = 'e1',
  String? description = 'Gece boyu canlı müzik.',
  String? ticketUrl = 'https://example.org/bilet',
  String? priceSourceUrl,
  String? imageUrl,
  bool requiresRegistration = false,
  PriceStatus priceStatus = PriceStatus.listed,
  double? priceMin = 250,
  double? priceMax = 450,
}) => MapEvent(
  id: id,
  title: 'Caz Gecesi',
  description: description,
  startsAt: _now.add(const Duration(days: 8, hours: 8)), // 12 Aralık 20:00
  endsAt: _now.add(const Duration(days: 8, hours: 10)),
  category: 'concert',
  venueId: 'v1',
  venueName: 'Kültürpark Sahnesi',
  venueAddress: 'Kültürpark, Konak/İzmir',
  lat: 38.4343,
  lng: 27.1463,
  priceMin: priceMin,
  priceMax: priceMax,
  priceStatus: priceStatus,
  priceSourceUrl: priceSourceUrl,
  ticketUrl: ticketUrl,
  imageUrl: imageUrl,
  requiresRegistration: requiresRegistration,
);

class _Auth implements AuthRepository {
  _Auth({this.signedIn = true});
  final bool signedIn;

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();
  @override
  Future<AppUser?> currentUser() async => signedIn
      ? AppUser(
          id: 'user',
          fullName: 'Deniz Test',
          email: 'deniz@test.local',
          role: UserRole.user,
          onboardingCompleted: true,
          kvkkConsentAt: DateTime(2026, 11, 1),
        )
      : null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeActions implements EventActions {
  _FakeActions({this.device = true, this.canShare = true, this.canCopy = true});
  final bool device;
  final bool canShare;
  final bool canCopy;
  final calendar = <MapEvent>[];
  final shared = <String>[];
  final copied = <String>[];
  final ics = <(String, String)>[];

  @override
  bool get hasDeviceCalendar => device;
  @override
  Future<bool> addToDeviceCalendar(MapEvent event) async {
    calendar.add(event);
    return true;
  }

  @override
  Future<bool> share(String text, {required String subject}) async {
    if (canShare) shared.add(text);
    return canShare;
  }

  @override
  Future<bool> saveIcs(String content, {required String fileName}) async {
    ics.add((fileName, content));
    return true;
  }

  @override
  Future<bool> copy(String text) async {
    if (canCopy) copied.add(text);
    return canCopy;
  }
}

class _FakeEvents extends DemoEventsRepository {
  _FakeEvents(this._detail);
  final Future<EventDetail?> Function(String id) _detail;
  final requested = <String>[];

  @override
  Future<EventDetail?> detail(String id) {
    requested.add(id);
    return _detail(id);
  }
}

Widget _screen(
  EventsRepository repo, {
  String id = 'e1',
  List<Uri>? opened,
  bool openResult = true,
  bool signedIn = true,
  EventActions? actions,
}) => ProviderScope(
  overrides: [
    authRepositoryProvider.overrideWithValue(_Auth(signedIn: signedIn)),
    eventActionsProvider.overrideWithValue(actions ?? _FakeActions()),
    eventsRepositoryProvider.overrideWithValue(repo),
    clockProvider.overrideWithValue(() => _now),
    savedEventsRepositoryProvider.overrideWithValue(
      DemoSavedEventsRepository(),
    ),
    urlOpenerProvider.overrideWithValue((uri) async {
      opened?.add(uri);
      return openResult;
    }),
  ],
  child: MaterialApp(home: EventDetailScreen(id: id)),
);

void main() {
  setUpAll(() => initializeDateFormatting('tr'));

  group('EventDetail.fromRow', () {
    test('RPC satırını etkinlik ve kaynak listesine çözer', () {
      final d = EventDetail.fromRow(_rpcRow);
      expect(d.event.title, 'Fixture Konser');
      expect(d.event.priceMin, 250);
      expect(d.event.lat, 38.423);
      expect(d.event.venueAddress, 'Konak/İzmir');
      expect(d.sources.single.name, 'Biletinial');
      expect(d.sources.single.url, 'https://biletinial.example/1');
    });

    test('kaynak yoksa ya da bozuksa boş liste, çökmez', () {
      expect(EventDetail.fromRow({..._rpcRow, 'sources': []}).sources, isEmpty);
      expect(
        EventDetail.fromRow({..._rpcRow, 'sources': null}).sources,
        isEmpty,
      );
      final d = EventDetail.fromRow({
        ..._rpcRow,
        'sources': [
          'metin',
          {'name': 'Adsız'},
          {'name': 'Boş', 'url': ''},
          {'url': 'https://a.example'},
        ],
      });
      expect(d.sources.single.name, 'https://a.example');
    });
  });

  group('EventShare', () {
    test('bağlantı web uygulamasındaki etkinlik sayfasıdır', () {
      expect(
        EventShare.link('e1').toString(),
        'https://slabarsk.github.io/event-map/#/event/e1',
      );
    });

    test('tahmini fiyat paylaşılan metinde de etiketlenir', () {
      final e = _event(priceStatus: PriceStatus.estimated);
      expect(EventShare.text(e), contains('250–450 ₺ (Tahmini)'));
      expect(EventShare.text(_event()), isNot(contains('Tahmini')));
    });

    test('Google Takvim adresi UTC saatleri ve konumu taşır', () {
      final uri = EventShare.googleCalendar(_event());
      expect(uri.queryParameters['action'], 'TEMPLATE');
      expect(uri.queryParameters['text'], 'Caz Gecesi');
      expect(uri.queryParameters['dates'], '20261212T170000Z/20261212T190000Z');
      expect(
        uri.queryParameters['location'],
        'Kültürpark Sahnesi, Kültürpark, Konak/İzmir',
      );
      expect(uri.queryParameters['details'], contains('#/event/e1'));
    });

    test('.ics: geçerli alanlar, CRLF, kaçış ve 75 bayt katlama', () {
      final e = _event(
        description:
            'Caz; blues, funk\nve sürprizler. ${'Uzun açıklama ' * 12}',
      );
      final ics = EventShare.ics(e, now: _now);
      expect(ics, startsWith('BEGIN:VCALENDAR\r\n'));
      expect(ics, endsWith('END:VCALENDAR\r\n'));
      expect(ics, contains('DTSTART:20261212T170000Z\r\n'));
      expect(ics, contains('DTEND:20261212T190000Z\r\n'));
      expect(ics, contains('DTSTAMP:20261204T090000Z\r\n'));
      expect(ics, contains('UID:e1@event-map\r\n'));
      expect(ics, contains('LOCATION:Kültürpark Sahnesi\\, Kültürpark\\, '));
      for (final line in ics.split('\r\n')) {
        expect(utf8.encode(line).length, lessThanOrEqualTo(75), reason: line);
      }
      // Katlanmış satırlar birleştirilince açıklama kaçışlı olarak geri gelir.
      final unfolded = ics.replaceAll('\r\n ', '');
      expect(
        unfolded,
        contains(r'DESCRIPTION:Caz\; blues\, funk\nve sürprizler.'),
      );
    });

    test('bitişi olmayan etkinlik iki saat sürer', () {
      final e = MapEvent(
        id: 'x',
        title: 'Söyleşi',
        startsAt: DateTime.utc(2026, 12, 12, 17),
        category: 'talk',
        venueId: 'v',
        venueName: 'Sahne',
        lat: 38.4,
        lng: 27.1,
      );
      expect(EventShare.endOf(e), DateTime.utc(2026, 12, 12, 19));
      expect(EventShare.icsFileName(e), 'soylesi.ics');
    });
  });

  group('EventFormat.fullDate', () {
    test('aynı gün içinde saat aralığı', () {
      final s = DateTime.utc(2026, 12, 12, 17); // 20:00
      expect(
        EventFormat.fullDate(s, endsAt: DateTime.utc(2026, 12, 12, 19)),
        '12 Aralık Cumartesi · 20:00–22:00',
      );
    });

    test('bitiş yoksa ya da başlangıca eşitse yalnızca başlangıç', () {
      final s = DateTime.utc(2026, 12, 12, 17);
      expect(EventFormat.fullDate(s), '12 Aralık Cumartesi · 20:00');
      expect(EventFormat.fullDate(s, endsAt: s), '12 Aralık Cumartesi · 20:00');
    });

    test('gece yarısını aşan etkinlikte ikinci gün yazılır', () {
      final s = DateTime.utc(2026, 12, 12, 20); // 23:00
      final e = DateTime.utc(2026, 12, 12, 23); // 13 Aralık 02:00
      expect(
        EventFormat.fullDate(s, endsAt: e),
        '12 Aralık Cumartesi · 23:00 – 13 Aralık Pazar 02:00',
      );
    });

    test('gün sınırı İstanbul saatine göre (UTC değil)', () {
      // 21:30 UTC = 00:30 İstanbul, ertesi gün.
      final s = DateTime.utc(2026, 12, 12, 21, 30);
      expect(EventFormat.fullDate(s), '13 Aralık Pazar · 00:30');
    });
  });

  group('EventFormat.relativeDay', () {
    final now = DateTime.utc(2026, 12, 4, 9); // 4 Aralık 12:00 İstanbul

    test('bugün ve yarın yazılır, sonrası null', () {
      expect(
        EventFormat.relativeDay(DateTime.utc(2026, 12, 4, 17), now: now),
        'Bugün',
      );
      expect(
        EventFormat.relativeDay(DateTime.utc(2026, 12, 5, 17), now: now),
        'Yarın',
      );
      expect(
        EventFormat.relativeDay(DateTime.utc(2026, 12, 6, 17), now: now),
        isNull,
      );
    });

    test('gün sınırı İstanbul saatine göre', () {
      // 21:30 UTC = ertesi gün 00:30 İstanbul.
      expect(
        EventFormat.relativeDay(DateTime.utc(2026, 12, 4, 21, 30), now: now),
        'Yarın',
      );
    });
  });

  group('webUri', () {
    test('yalnızca http ve https açılır', () {
      expect(webUri('https://a.example/x?y=1')?.host, 'a.example');
      expect(webUri(' http://a.example ')?.scheme, 'http');
      expect(webUri('javascript:alert(1)'), isNull);
      expect(webUri('intent://x#Intent;end'), isNull);
      expect(webUri('file:///etc/passwd'), isNull);
      expect(webUri('/goreli/yol'), isNull);
      expect(webUri('https://'), isNull);
      expect(webUri(''), isNull);
      expect(webUri(null), isNull);
    });

    test('yol tarifi adresi hedef koordinatı taşır', () {
      final u = directionsUri(38.4343, 27.1463);
      expect(u.host, 'www.google.com');
      expect(u.queryParameters['destination'], '38.4343,27.1463');
    });
  });

  group('DemoEventsRepository.detail', () {
    test('kimliğiyle bulur, olmayan kimlik için null döner', () async {
      final repo = DemoEventsRepository(clock: () => _now);
      final all = await repo.upcoming(
        from: _now.subtract(const Duration(days: 30)),
      );
      final first = all.first;
      expect((await repo.detail(first.id))?.event.title, first.title);
      expect(await repo.detail('yok'), isNull);
    });
  });

  group('EventDetailScreen', () {
    testWidgets(
      'etkinliği Supabase repository\'sinden kimliğiyle okur ve gösterir',
      (tester) async {
        final repo = _FakeEvents((_) async => EventDetail(event: _event()));
        await tester.pumpWidget(_screen(repo));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        await tester.pumpAndSettle();

        expect(repo.requested, ['e1']);
        expect(find.text('Caz Gecesi'), findsOneWidget);
        expect(find.text('Konser'), findsOneWidget);
        expect(find.text('12 Aralık Cumartesi · 20:00–22:00'), findsOneWidget);
        expect(find.text('Kültürpark Sahnesi'), findsOneWidget);
        expect(find.text('Kültürpark, Konak/İzmir'), findsOneWidget);
        expect(find.text('250–450 ₺'), findsOneWidget);
        expect(find.text('Gece boyu canlı müzik.'), findsOneWidget);
        expect(find.text('Bilet sayfasını aç'), findsOneWidget);
        // Görseli olmayan etkinlikte kategori rengiyle yedek kapak çıkar.
        expect(
          find.byKey(const ValueKey('event-detail-image-fallback')),
          findsOneWidget,
        );
        expect(find.byTooltip('Kaydet'), findsOneWidget);
      },
    );

    testWidgets('bilet düğmesi bileti, mekân satırı yol tarifini açar', (
      tester,
    ) async {
      final opened = <Uri>[];
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, opened: opened));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-ticket')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('event-detail-ticket')));
      await tester.pump();
      expect(opened.single.toString(), 'https://example.org/bilet');

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-venue')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('event-detail-venue')));
      await tester.pump();
      expect(opened.last.host, 'www.google.com');
      expect(opened.last.queryParameters['destination'], '38.4343,27.1463');
    });

    testWidgets('bağlantı açılamazsa kullanıcıya haber verir', (tester) async {
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, openResult: false));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-ticket')),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('event-detail-ticket')));
      await tester.pump();
      expect(find.text('Bağlantı açılamadı.'), findsOneWidget);
    });

    testWidgets('başvuruyla katılımda düğme ve rozet buna göre', (
      tester,
    ) async {
      final repo = _FakeEvents(
        (_) async => EventDetail(
          event: _event(
            requiresRegistration: true,
            priceStatus: PriceStatus.unknown,
            priceMin: null,
            priceMax: null,
          ),
        ),
      );
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();

      expect(find.text('Başvuru sayfasını aç'), findsOneWidget);
      expect(find.text('Başvuru ile'), findsOneWidget);
      expect(find.text('Fiyat bilinmiyor'), findsNothing);
    });

    testWidgets('tahmini fiyat her zaman "Tahmini" rozetiyle gösterilir', (
      tester,
    ) async {
      final repo = _FakeEvents(
        (_) async =>
            EventDetail(event: _event(priceStatus: PriceStatus.estimated)),
      );
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();
      expect(find.text('Tahmini'), findsOneWidget);
    });

    testWidgets('http(s) olmayan bilet adresi için düğme çıkmaz', (
      tester,
    ) async {
      final repo = _FakeEvents(
        (_) async => EventDetail(
          event: _event(
            ticketUrl: 'javascript:alert(1)',
            priceSourceUrl: 'intent://x',
          ),
          sources: const [
            EventSourceLink(name: 'Kötü', url: 'javascript:alert(2)'),
            EventSourceLink(name: 'İyi', url: 'https://iyi.example/a'),
          ],
        ),
      );
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('event-detail-ticket')), findsNothing);
      expect(
        find.byKey(const ValueKey('event-detail-price-source')),
        findsNothing,
      );
      expect(find.text('Kötü'), findsNothing);
      expect(find.text('İyi'), findsOneWidget);
      expect(find.text('iyi.example'), findsOneWidget);
    });

    testWidgets('kaynaklar listelenir ve dokununca açılır', (tester) async {
      final opened = <Uri>[];
      final repo = _FakeEvents(
        (_) async => EventDetail(
          event: _event(),
          sources: const [
            EventSourceLink(name: 'Biletinial', url: 'https://b.example/1'),
          ],
        ),
      );
      await tester.pumpWidget(_screen(repo, opened: opened));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Biletinial'));
      await tester.pump();
      await tester.tap(find.text('Biletinial'));
      await tester.pump();
      expect(opened.single.toString(), 'https://b.example/1');
    });

    testWidgets('açıklaması ve kaynağı olmayan etkinlikte bölümler çıkmaz', (
      tester,
    ) async {
      final repo = _FakeEvents(
        (_) async => EventDetail(event: _event(description: '  ')),
      );
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();
      expect(find.text('HAKKINDA'), findsNothing);
      expect(find.text('KAYNAKLAR'), findsNothing);
    });

    testWidgets('görsel yüklenemezse yedek kapak gösterilir', (tester) async {
      final repo = _FakeEvents(
        (_) async => EventDetail(
          event: _event(imageUrl: 'https://example.invalid/afis.jpg'),
        ),
      );
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('event-detail-image-fallback')),
        findsOneWidget,
      );
    });

    testWidgets('olmayan etkinlik için "bulunamadı" gösterir', (tester) async {
      final repo = _FakeEvents((_) async => null);
      await tester.pumpWidget(_screen(repo, id: 'yok'));
      await tester.pumpAndSettle();
      expect(find.text('Etkinlik bulunamadı'), findsOneWidget);
      expect(find.byTooltip('Kaydet'), findsNothing);
    });

    testWidgets('hata mesajı gösterir, "Tekrar dene" yeniden okur', (
      tester,
    ) async {
      var fail = true;
      final repo = _FakeEvents((_) async {
        if (fail) throw const EventsFailure('Etkinlik yüklenemedi.');
        return EventDetail(event: _event());
      });
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();
      expect(find.text('Etkinlik yüklenemedi.'), findsOneWidget);

      fail = false;
      await tester.tap(find.text('Tekrar dene'));
      await tester.pumpAndSettle();
      expect(repo.requested, ['e1', 'e1']);
      expect(find.text('Caz Gecesi'), findsOneWidget);
    });

    testWidgets('kaydedilmiş etkinlikte hatırlatıcı çipi görünür', (
      tester,
    ) async {
      final saved = DemoSavedEventsRepository();
      await saved.save(_event());
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(_Auth()),
            eventsRepositoryProvider.overrideWithValue(repo),
            clockProvider.overrideWithValue(() => _now),
            savedEventsRepositoryProvider.overrideWithValue(saved),
          ],
          child: const MaterialApp(home: EventDetailScreen(id: 'e1')),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Kayıttan çıkar'), findsOneWidget);
      expect(find.byKey(const ValueKey('reminder-chip-e1')), findsOneWidget);
    });

    testWidgets('paylaş: metin başlık, tarih, mekân ve bağlantıyı içerir', (
      tester,
    ) async {
      final actions = _FakeActions();
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, actions: actions));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-share')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-share')));
      await tester.pumpAndSettle();

      final text = actions.shared.single;
      expect(text, contains('Caz Gecesi'));
      expect(text, contains('12 Aralık Cumartesi · 20:00–22:00'));
      expect(text, contains('Kültürpark Sahnesi'));
      expect(text, contains('#/event/e1'));
      expect(actions.copied, isEmpty);
    });

    testWidgets('paylaşım sayfası yoksa bağlantı panoya kopyalanır', (
      tester,
    ) async {
      final actions = _FakeActions(canShare: false);
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, actions: actions));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-share')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-share')));
      await tester.pumpAndSettle();

      expect(actions.copied, [EventShare.link('e1').toString()]);
      expect(find.text('Bağlantı kopyalandı'), findsOneWidget);
    });

    testWidgets('pano da kapalıysa bağlantı seçilebilir olarak gösterilir', (
      tester,
    ) async {
      final actions = _FakeActions(canShare: false, canCopy: false);
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, actions: actions));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-share')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-share')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('event-share-link')), findsOneWidget);
      expect(find.text(EventShare.link('e1').toString()), findsOneWidget);
      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('event-share-link')), findsNothing);
    });

    testWidgets('telefonda takvim uygulaması ve Google Takvim sunulur', (
      tester,
    ) async {
      final actions = _FakeActions();
      final opened = <Uri>[];
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, actions: actions, opened: opened));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-calendar')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-calendar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-ics')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('calendar-device')));
      await tester.pumpAndSettle();
      expect(actions.calendar.single.id, 'e1');

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-calendar')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-calendar')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('calendar-google')));
      await tester.pumpAndSettle();
      expect(opened.single.host, 'calendar.google.com');
    });

    testWidgets('web\'de .ics dosyası indirilir', (tester) async {
      final actions = _FakeActions(device: false);
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, actions: actions));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('event-detail-calendar')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('event-detail-calendar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('calendar-device')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('calendar-ics')));
      await tester.pumpAndSettle();

      final (name, content) = actions.ics.single;
      expect(name, 'caz-gecesi.ics');
      expect(content, contains('SUMMARY:Caz Gecesi'));
    });

    testWidgets('oturumsuz gelen sayfayı görür, kaydet yerine katıl çağrısı', (
      tester,
    ) async {
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo, signedIn: false));
      await tester.pumpAndSettle();

      expect(find.text('Caz Gecesi'), findsOneWidget);
      expect(find.byTooltip('Kaydet'), findsNothing);
      expect(find.byKey(const ValueKey('event-detail-join')), findsOneWidget);
      expect(find.byKey(const ValueKey('event-detail-share')), findsOneWidget);
    });

    testWidgets('kaydedilmemiş etkinlikte hatırlatıcı çipi yok', (
      tester,
    ) async {
      final repo = _FakeEvents((_) async => EventDetail(event: _event()));
      await tester.pumpWidget(_screen(repo));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reminder-chip-e1')), findsNothing);
    });
  });

  testWidgets('karta dokunmak /event/<id> detay sayfasını açar', (
    tester,
  ) async {
    final repo = _FakeEvents((id) async => EventDetail(event: _event(id: id)));
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: EventCard(event: _event(), now: _now, showVenue: true),
          ),
        ),
        GoRoute(
          path: Routes.event,
          builder: (_, s) => EventDetailScreen(id: s.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          eventsRepositoryProvider.overrideWithValue(repo),
          clockProvider.overrideWithValue(() => _now),
          savedEventsRepositoryProvider.overrideWithValue(
            DemoSavedEventsRepository(),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('event-card-e1')));
    await tester.pumpAndSettle();

    expect(find.byType(EventDetailScreen), findsOneWidget);
    expect(repo.requested, ['e1']);
    expect(find.byKey(const ValueKey('event-detail-title')), findsOneWidget);

    // Geri tuşu listeye döner.
    await tester.tap(find.byTooltip('Geri'));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailScreen), findsNothing);
  });

  testWidgets('karttaki yer imi detay sayfasını açmaz, yalnızca kaydeder', (
    tester,
  ) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: EventCard(event: _event(), now: _now),
          ),
        ),
        GoRoute(
          path: Routes.event,
          builder: (_, s) => EventDetailScreen(id: s.pathParameters['id']!),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          savedEventsRepositoryProvider.overrideWithValue(
            DemoSavedEventsRepository(),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );

    await tester.tap(find.byTooltip('Kaydet'));
    await tester.pumpAndSettle();
    expect(find.byType(EventDetailScreen), findsNothing);
  });

  test('Routes.eventPath kimliği adres için kaçırır', () {
    expect(Routes.eventPath('a/b c'), '/event/a%2Fb%20c');
  });
}
