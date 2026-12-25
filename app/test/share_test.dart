import 'dart:convert';
import 'dart:typed_data';

import 'package:event_map/core/router/app_router.dart';
import 'package:event_map/core/theme/app_theme.dart';
import 'package:event_map/features/admin/domain/review_event.dart';
import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/data/demo_events_repository.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/organizer/application/organizer_providers.dart';
import 'package:event_map/features/organizer/data/organizer_repository.dart';
import 'package:event_map/features/organizer/domain/organizer_event.dart';
import 'package:event_map/features/organizer/presentation/submit_event_screen.dart';
import 'package:event_map/features/share/application/share_providers.dart';
import 'package:event_map/features/share/data/share_repository.dart';
import 'package:event_map/features/share/domain/share_models.dart';
import 'package:event_map/features/share/presentation/share_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

class _Auth implements AuthRepository {
  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();
  @override
  Future<AppUser?> currentUser() async => AppUser(
    id: 'user',
    fullName: 'Deniz Test',
    email: 'deniz@test.local',
    role: UserRole.user,
    onboardingCompleted: true,
    kvkkConsentAt: DateTime(2026, 11, 1),
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('tr');
  });
  setUp(() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if ('${details.exception}'.contains('GoogleFonts')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  });

  testWidgets('paylaşım menüsünden gelen gönderi /share ekranını açar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(_Auth()),
        eventsRepositoryProvider.overrideWithValue(DemoEventsRepository()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authControllerProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) => MaterialApp.router(
            theme: AppTheme.light(),
            routerConfig: ref.watch(routerProvider),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final router = container.read(routerProvider);
    String location() =>
        router.routerDelegate.currentConfiguration.uri.toString();
    expect(location(), Routes.home);

    container
        .read(incomingShareProvider.notifier)
        .set(const SharePayload(url: 'https://www.instagram.com/p/C7/'));
    await tester.pumpAndSettle();

    expect(location(), Routes.share);
    expect(find.text('https://www.instagram.com/p/C7/'), findsOneWidget);
    // Ekran gönderiyi aldı; geri dönünce tekrar açılmaz.
    expect(container.read(incomingShareProvider), isNull);
    router.go(Routes.home);
    await tester.pumpAndSettle();
    expect(location(), Routes.home);
  });

  group('SharePayload', () {
    test('paylaşılan metinden bağlantı ve kalan açıklama ayrılır', () {
      final p = SharePayload.fromSharedText(
        'Cuma akşamı buradayız! https://www.instagram.com/p/C1x/?igsh=abc',
      );
      expect(p.url, 'https://www.instagram.com/p/C1x/?igsh=abc');
      expect(p.caption, 'Cuma akşamı buradayız!');

      final onlyUrl = SharePayload.fromSharedText(
        'https://www.instagram.com/reel/X/',
      );
      expect(onlyUrl.caption, isNull);
      expect(SharePayload.fromSharedText('bağlantısız metin').url, isNull);
    });

    test('toBody yalnızca dolu alanları ve base64 görseli gönderir', () {
      final body = SharePayload(
        url: 'https://www.instagram.com/p/a/',
        caption: '  ',
        imageBytes: _png,
        imageMime: 'image/png',
      ).toBody();
      expect(body.keys, ['url', 'image']);
      expect(body['image'], {
        'media_type': 'image/png',
        'data': base64Encode(_png),
      });
    });

    test('sniffImageMime imzadan türü bulur, HEIC desteklenmez', () {
      expect(sniffImageMime(_png), 'image/png');
      expect(
        sniffImageMime(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])),
        'image/jpeg',
      );
      expect(
        sniffImageMime(
          Uint8List.fromList(utf8.encode('RIFF\x00\x00\x00\x00WEBPVP8')),
        ),
        'image/webp',
      );
      expect(
        sniffImageMime(
          Uint8List.fromList(utf8.encode('\x00\x00\x00\x18ftypheic')),
        ),
        isNull,
      );
    });

    test('sharedEventParams kaynak bağlantısını ekler', () {
      final params = sharedEventParams(
        EventDraft(
          title: 'X',
          category: 'concert',
          startsAt: DateTime.utc(2026, 12, 10, 18),
          venueId: 'v1',
        ),
        'https://www.instagram.com/p/a/',
      );
      expect(params['p_source_url'], 'https://www.instagram.com/p/a/');
      expect(params['p_venue_id'], 'v1');
    });
  });

  group('ShareReadResult.fromJson', () {
    Map<String, dynamic> draft() => {
      'title': 'Akustik',
      'description': null,
      'starts_at': '2026-12-11T18:00:00.000Z',
      'ends_at': null,
      'venue_name': 'Alsancak Sahne',
      'address': 'Alsancak',
      'category': 'concert',
      'price_min': 250,
      'price_max': 250,
      'is_free': false,
      'ticket_url': null,
      'requires_registration': false,
      'in_izmir': true,
    };

    test('kayıtlı mekân seçili gelir', () {
      final r = ShareReadResult.fromJson({
        'is_event': true,
        'draft': draft(),
        'venue': {
          'id': 'v1',
          'name': 'Alsancak Sahne',
          'address': 'Kıbrıs Şehitleri',
          'lat': 38.43,
          'lng': 27.14,
          'match': 'known',
        },
        'source_url': 'https://www.instagram.com/p/a/',
      });
      expect(r.isEvent, isTrue);
      expect(r.prefill!.knownVenue!.id, 'v1');
      expect(r.prefill!.startsAt, DateTime.utc(2026, 12, 11, 18));
      expect(r.prefill!.priceMin, 250);
      expect(r.sourceUrl, 'https://www.instagram.com/p/a/');
    });

    test('geocode önerisinde mekân kimliği yoktur', () {
      final r = ShareReadResult.fromJson({
        'is_event': true,
        'draft': draft(),
        'venue': {
          'id': null,
          'name': 'Alsancak Sahne',
          'address': 'Alsancak',
          'lat': 38.43,
          'lng': 27.14,
          'match': 'geocoded',
        },
        'source_url': null,
      });
      expect(r.prefill!.knownVenue, isNull);
      expect(r.prefill!.venueMatch, VenueMatch.geocoded);
      expect(r.prefill!.lat, 38.43);
    });

    test('şehir durumu; eski sunucuda in_izmir\'den türer', () {
      ShareCity city(Map<String, dynamic> d) => ShareReadResult.fromJson({
        'is_event': true,
        'draft': d,
        'venue': null,
      }).prefill!.city;
      expect(city({...draft(), 'city': 'unstated'}), ShareCity.unstated);
      expect(city({...draft(), 'city': 'elsewhere'}), ShareCity.elsewhere);
      expect(city(draft()), ShareCity.izmir);
      expect(city({...draft(), 'in_izmir': false}), ShareCity.elsewhere);
    });

    test('etkinlik olmayan gönderi', () {
      final r = ShareReadResult.fromJson({
        'is_event': false,
        'draft': null,
        'venue': null,
        'source_url': null,
      });
      expect(r.isEvent, isFalse);
      expect(r.prefill, isNull);
    });
  });

  test(
    'payloadFromShared: bağlantı + görsel, desteklenmeyen görsel atlanır',
    () async {
      final files = [
        SharedMediaFile(
          path: 'https://www.instagram.com/p/C1/?igsh=x',
          type: SharedMediaType.text,
        ),
        SharedMediaFile(path: '/tmp/a.heic', type: SharedMediaType.image),
        SharedMediaFile(path: '/tmp/b.png', type: SharedMediaType.image),
      ];
      final p = await payloadFromShared(
        files,
        readBytes: (path) async => path.endsWith('.png')
            ? _png
            : Uint8List.fromList(utf8.encode('\x00\x00\x00\x18ftypheic')),
      );
      expect(p!.url, 'https://www.instagram.com/p/C1/?igsh=x');
      expect(p.imageMime, 'image/png');
      expect(await payloadFromShared(const []), isNull);
    },
  );

  test('ReviewEvent: paylaşım kaynağı ve gönderi bağlantısı', () {
    final e = ReviewEvent.fromJson({
      'id': 'e1',
      'title': 'X',
      'starts_at': '2026-12-10T18:00:00Z',
      'category': 'concert',
      'created_at': '2026-12-07T10:00:00Z',
      'origin': 'share',
      'event_sources': [
        {'url': 'https://www.instagram.com/p/C1/'},
      ],
      'profiles': {'full_name': 'Paylaşan', 'organization': null},
    });
    expect(e.isShare, isTrue);
    expect(e.sourceUrl, 'https://www.instagram.com/p/C1/');

    final manual = ReviewEvent.fromJson({
      'id': 'e2',
      'title': 'Y',
      'starts_at': '2026-12-10T18:00:00Z',
      'category': 'concert',
      'created_at': '2026-12-07T10:00:00Z',
      'origin': 'share',
      'event_sources': [
        {'url': 'share:e2'},
      ],
    });
    expect(manual.sourceUrl, isNull);
  });

  test('MapEvent.fromRow: status pending → pending', () {
    Map<String, dynamic> row(String status) => {
      'id': 'e1',
      'title': 'X',
      'starts_at': '2026-12-10T18:00:00Z',
      'category': 'concert',
      'venue_id': 'v1',
      'venue_name': 'Sahne',
      'lat': 38.4,
      'lng': 27.1,
      'status': status,
    };
    expect(MapEvent.fromRow(row('pending')).pending, isTrue);
    expect(MapEvent.fromRow(row('published')).pending, isFalse);
  });

  group('paylaşım akışı', () {
    late DemoShareRepository shares;

    Future<void> pump(
      WidgetTester tester, {
      SharePayload? initial,
      bool live = false,
      ShareCity? city,
    }) async {
      await tester.binding.setSurfaceSize(const Size(800, 3200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      shares = city != null
          ? _CityShareRepository(city)
          : live
          ? _ReadingShareRepository()
          : DemoShareRepository();
      final router = GoRouter(
        initialLocation: '/share',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const Scaffold(body: Text('ANA')),
          ),
          GoRoute(
            path: '/map',
            builder: (_, _) => const Scaffold(body: Text('HARİTA')),
          ),
          GoRoute(
            path: '/share',
            builder: (_, _) => ShareScreen(
              initial: initial,
              showTiles: false,
              pickImage: () async => _png,
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shareRepositoryProvider.overrideWithValue(shares),
            organizerRepositoryProvider.overrideWithValue(
              DemoOrganizerRepository(),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('demo modunda gönderinin okunmadığı söylenir', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('share-demo-note')), findsOneWidget);
    });

    testWidgets('gerçek okumada demo notu çıkmaz', (tester) async {
      await pump(tester, live: true);
      expect(find.byKey(const ValueKey('share-demo-note')), findsNothing);
    });

    testWidgets('yalnızca bağlantıyla okunmaz, ekran görüntüsü istenir', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const SharePayload(url: 'https://www.instagram.com/p/C1/'),
      );
      expect(find.text('https://www.instagram.com/p/C1/'), findsOneWidget);
      await tester.tap(find.text('Bilgileri oku'));
      await tester.pumpAndSettle();
      expect(find.textContaining('bilgileri okuyamıyoruz'), findsOneWidget);
      expect(find.text('PAYLAŞIMI ONAYLA'), findsNothing);
    });

    testWidgets('görselden taslak → dolu onay formu → haritaya ekle', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const SharePayload(url: 'https://www.instagram.com/p/C1/'),
      );
      await tester.tap(find.byKey(const ValueKey('share-pick-image')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-image')), findsOneWidget);

      await tester.tap(find.text('Bilgileri oku'));
      await tester.pumpAndSettle();

      // Onay formu taslakla dolu açılır.
      expect(find.text('PAYLAŞIMI ONAYLA'), findsOneWidget);
      expect(find.text('Kordon Akustik Gece'), findsOneWidget);
      expect(find.text('Kültürpark Açık Hava Tiyatrosu'), findsOneWidget);
      expect(find.text('250'), findsOneWidget);

      await tester.tap(find.text('Haritaya ekle'));
      await tester.pumpAndSettle();

      expect(find.text('HARİTA'), findsOneWidget);
      final (draft, sourceUrl) = shares.submitted.single;
      expect(sourceUrl, 'https://www.instagram.com/p/C1/');
      expect(draft.title, 'Kordon Akustik Gece');
      expect(draft.category, 'concert');
      expect(draft.venueId, 'venue-kulturpark');
      expect(draft.priceMin, 250);
    });

    testWidgets('İzmir dışı etkinlikte uyarı çıkar, Tamam boş ekrana döner', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const SharePayload(
          url: 'https://www.instagram.com/p/C3/',
          caption: 'Zorlu PSM, İstanbul konseri',
        ),
        city: ShareCity.elsewhere,
      );
      await tester.tap(find.byKey(const ValueKey('share-pick-image')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-image')), findsOneWidget);
      await tester.showKeyboard(find.byKey(const ValueKey('share-caption')));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text('Bilgileri oku'));
      await tester.pumpAndSettle();

      expect(find.text("Bu etkinlik İzmir'de değil"), findsOneWidget);
      expect(
        find.text("Lütfen İzmir'de olan etkinliklerden ekleyiniz."),
        findsOneWidget,
      );
      expect(find.text('PAYLAŞIMI ONAYLA'), findsNothing);

      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('share-outside-izmir')), findsNothing);
      expect(find.text("INSTAGRAM'DAN EKLE"), findsOneWidget);
      // Bağlantı, açıklama ve görsel sıfırlanır.
      for (final key in ['share-url', 'share-caption']) {
        final field = tester.widget<TextField>(find.byKey(ValueKey(key)));
        expect(field.controller!.text, isEmpty, reason: key);
      }
      expect(find.byKey(const ValueKey('share-image')), findsNothing);
      expect(find.byKey(const ValueKey('share-pick-image')), findsOneWidget);
      // Klavye boş alan için yeniden açılmaz.
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.text('PAYLAŞIMI ONAYLA'), findsNothing);
      expect(shares.submitted, isEmpty);
    });

    testWidgets('şehir yazmayan gönderide uyarı kartı çıkmaz, form açılır', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const SharePayload(caption: 'Cuma akşamı akustik konser'),
        city: ShareCity.unstated,
      );
      await tester.tap(find.text('Bilgileri oku'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('share-outside-izmir')), findsNothing);
      expect(find.text('PAYLAŞIMI ONAYLA'), findsOneWidget);
    });

    testWidgets('bilgileri kendim gireceğim: boş form, bağlantı korunur', (
      tester,
    ) async {
      await pump(
        tester,
        initial: const SharePayload(url: 'https://www.instagram.com/p/C9/'),
      );
      await tester.tap(find.text('Bilgileri kendim gireceğim'));
      await tester.pumpAndSettle();
      expect(find.text('PAYLAŞIMI ONAYLA'), findsOneWidget);
      expect(find.text('https://www.instagram.com/p/C9/'), findsOneWidget);
      expect(find.textContaining('Gönderiden bilgi okunamadı'), findsOneWidget);
    });
  });

  testWidgets('geocode edilmiş mekân yeni mekân olarak işaretli gelir', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.utc(2026, 12, 7, 9);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: SubmitEventScreen(
            showTiles: false,
            now: now,
            share: ShareContext(
              sourceUrl: 'https://www.instagram.com/p/C2/',
              prefill: EventPrefill(
                title: 'Bostanlı Atölye',
                category: 'workshop',
                startsAt: DateTime.utc(2026, 12, 9, 16, 30),
                venueName: 'Bostanlı Kafe',
                venueAddress: 'Bostanlı',
                lat: 38.456,
                lng: 27.097,
                venueMatch: VenueMatch.geocoded,
                isFree: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bostanlı Kafe'), findsOneWidget);
    expect(
      find.textContaining('Mekânın konumunu tahmin ettik'),
      findsOneWidget,
    );
    // 16:30 UTC = 19:30 İzmir.
    expect(find.text('Başlangıç 19:30'), findsOneWidget);
    final free = tester.widget<SwitchListTile>(
      find.widgetWithText(SwitchListTile, 'Ücretsiz'),
    );
    expect(free.value, isTrue);
  });

  testWidgets('şehir yazmayan gönderide İzmir\'de mi diye sorulur', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Future<void> pump(ShareCity city) async {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(city),
          child: MaterialApp(
            home: SubmitEventScreen(
              showTiles: false,
              now: DateTime.utc(2026, 12, 7, 9),
              share: ShareContext(
                prefill: EventPrefill(
                  title: 'Akustik',
                  startsAt: DateTime.utc(2026, 12, 9, 18),
                  city: city,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(ShareCity.unstated);
    expect(find.textContaining('emin misin?'), findsOneWidget);

    await pump(ShareCity.izmir);
    expect(find.textContaining('emin misin?'), findsNothing);
  });

  testWidgets('geçmiş tarihli taslakta tarih alınmaz ve uyarı çıkar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: SubmitEventScreen(
            showTiles: false,
            now: DateTime.utc(2026, 12, 7, 9),
            share: ShareContext(
              prefill: EventPrefill(
                title: 'Eski',
                startsAt: DateTime.utc(2026, 11, 1, 18),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('gelecek bir tarih'), findsOneWidget);
    expect(find.text('Başlangıç 20:00'), findsOneWidget);
  });
}

/// Gönderiyi okuyan (canlı) repository gibi davranır; ekranın demo notunu
/// göstermediğini sınamak için.
class _ReadingShareRepository extends DemoShareRepository {
  @override
  bool get readsPosts => true;
}

/// Gönderide geçen şehri sabitler.
class _CityShareRepository extends DemoShareRepository {
  _CityShareRepository(this.city);
  final ShareCity city;

  @override
  Future<ShareReadResult> read(SharePayload payload) async => ShareReadResult(
    isEvent: true,
    prefill: EventPrefill(title: 'Konser', city: city),
  );
}
