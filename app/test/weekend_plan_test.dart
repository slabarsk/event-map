import 'dart:async';

import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/data/events_repository.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/events/domain/event_detail.dart';
import 'package:event_map/features/reminders/application/reminders_provider.dart';
import 'package:event_map/features/reminders/data/reminder_scheduler.dart';
import 'package:event_map/features/saved/application/saved_providers.dart';
import 'package:event_map/features/saved/data/saved_events_repository.dart';
import 'package:event_map/features/weekend/domain/weekend_planner.dart';
import 'package:event_map/features/weekend/presentation/weekend_plan_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 11, 27, 7); // Cuma 10:00, İstanbul.

/// Saatler UTC; İstanbul = UTC + 3.
MapEvent _event(
  String id,
  DateTime start, {
  String category = 'concert',
  double? price,
  PriceStatus status = PriceStatus.listed,
  DateTime? end,
}) => MapEvent(
  id: id,
  title: id,
  startsAt: start,
  endsAt: end,
  category: category,
  priceMin: price,
  priceMax: price,
  priceStatus: status,
  venueId: 'v-$id',
  venueName: 'Mekân $id',
  lat: 38.43,
  lng: 27.14,
);

final _friJazz = _event('fri-jazz', DateTime.utc(2026, 11, 27, 17), price: 0);
final _friRock = _event('fri-rock', DateTime.utc(2026, 11, 27, 18), price: 0);
final _satTheatre = _event(
  'sat-theatre',
  DateTime.utc(2026, 11, 28, 17),
  category: 'theatre',
  price: 150,
);
final _satExhibition = _event(
  'sat-exhibition',
  DateTime.utc(2026, 11, 28, 8),
  category: 'exhibition',
  price: 0,
);
final _sunSymphony = _event(
  'sun-symphony',
  DateTime.utc(2026, 11, 29, 16),
  price: 300,
  status: PriceStatus.estimated,
);
final _friNoon = _event('fri-noon', DateTime.utc(2026, 11, 27, 9), price: 0);
final _monday = _event('monday', DateTime.utc(2026, 11, 30, 17), price: 0);

final _all = [
  _friJazz,
  _friRock,
  _satTheatre,
  _satExhibition,
  _sunSymphony,
  _friNoon,
  _monday,
];

List<String> _ids(WeekendPlan plan) => [for (final e in plan.stops) e.id];

class _Events implements EventsRepository {
  _Events(this.events);
  final List<MapEvent> events;

  @override
  Future<List<MapEvent>> upcoming({
    required DateTime from,
    DateTime? to,
    Set<String> categories = const {},
    int? maxPrice,
    LatLng? location,
    int? radiusM,
  }) async => events;

  @override
  Future<EventDetail?> detail(String id) async => null;
}

class _Auth implements AuthRepository {
  _Auth(this.user);
  final AppUser user;

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();
  @override
  Future<AppUser?> currentUser() async => user;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Scheduler implements ReminderScheduler {
  _Scheduler({this.granted = true});
  final bool granted;
  final scheduled = <int, DateTime>{};

  @override
  Future<bool> requestPermission() async => granted;
  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async => scheduled[id] = at;
  @override
  Future<void> cancel(int id) async => scheduled.remove(id);
  @override
  Future<void> cancelPending() async => scheduled.clear();
  @override
  Future<void> clear() async => scheduled.clear();
}

const _concertFan = UserPreferences(categories: {'concert'});

void main() {
  group('Hafta sonu planları', () {
    test('ilgi alanı, ücretsiz ve yeni türler için ayrı planlar çıkar', () {
      final plans = WeekendPlanner.suggest(_all, _concertFan, _now);
      expect(plans.map((p) => p.title), [
        'Sana göre',
        'Cebini yormayan',
        'Yeni bir şey dene',
      ]);
      // Cuma 20:00 cazından sonra 21:00 rock çakışır; hafta sonu dışındakiler
      // (cuma öğlen, pazartesi) hiç önerilmez.
      expect(_ids(plans[0]), ['fri-jazz', 'sat-exhibition', 'sun-symphony']);
      expect(plans[0].pitch, 'İlgi alanların önde: Konser.');
      expect(_ids(plans[1]), ['fri-jazz', 'sat-exhibition']);
      expect(_ids(plans[2]), ['fri-jazz', 'sat-exhibition', 'sat-theatre']);
    });

    test('maliyet satırı tahmini fiyatı belirtir', () {
      final plans = WeekendPlanner.suggest(_all, _concertFan, _now);
      expect(plans[0].costLine, 'Kişi başı en az 300 ₺ (tahmini)');
      expect(plans[1].costLine, 'Tamamı ücretsiz');
      expect(plans[2].costLine, 'Kişi başı en az 150 ₺');
    });

    test('bütçe tercihi uygulanır; aynı planlar tekrar edilmez', () {
      final free = WeekendPlanner.suggest(
        _all,
        const UserPreferences(freeOnly: true),
        _now,
      );
      final ids = {for (final p in free) ..._ids(p)};
      expect(ids, isNot(contains('sat-theatre')));
      expect(ids, isNot(contains('sun-symphony')));
      final capped = WeekendPlanner.suggest(
        _all,
        const UserPreferences(maxPrice: 200),
        _now,
      );
      expect({for (final p in capped) ..._ids(p)}, contains('sat-theatre'));
      expect({
        for (final p in capped) ..._ids(p),
      }, isNot(contains('sun-symphony')));

      final single = WeekendPlanner.suggest([_friJazz], _concertFan, _now);
      expect(single, hasLength(1));
      expect(WeekendPlanner.suggest([_monday], _concertFan, _now), isEmpty);
    });

    test('bir güne en fazla iki etkinlik; aralarında yol payı kalır', () {
      final saturday = [
        for (final h in [6, 10, 14])
          _event('sat-$h', DateTime.utc(2026, 11, 28, h), price: 0),
      ];
      final plan = WeekendPlanner.suggest(saturday, _concertFan, _now).first;
      expect(plan.stops, hasLength(WeekendPlanner.maxPerDay));
      final tight = _event('tight', DateTime.utc(2026, 11, 28, 8, 15));
      expect(WeekendPlanner.overlaps(saturday.first, tight), isTrue);
      final later = _event('later', DateTime.utc(2026, 11, 28, 8, 30));
      expect(WeekendPlanner.overlaps(saturday.first, later), isFalse);
    });
  });

  group('Planla ekranı', () {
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

    Future<DemoSavedEventsRepository> pump(
      WidgetTester tester,
      _Scheduler scheduler,
    ) async {
      await tester.binding.setSurfaceSize(const Size(430, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final saved = DemoSavedEventsRepository();
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const WeekendPlanScreen()),
          GoRoute(
            path: '/saved',
            builder: (_, _) => const Scaffold(body: Text('Kayıtlı ekranı')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(
              _Auth(
                const AppUser(
                  id: 'u1',
                  email: 'u1@test.local',
                  fullName: 'Deneme Kullanıcı',
                  role: UserRole.user,
                  onboardingCompleted: true,
                  preferences: _concertFan,
                ),
              ),
            ),
            eventsRepositoryProvider.overrideWithValue(_Events(_all)),
            savedEventsRepositoryProvider.overrideWithValue(saved),
            reminderSchedulerProvider.overrideWithValue(scheduler),
            clockProvider.overrideWithValue(() => _now),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return saved;
    }

    testWidgets('seçilen plan kaydedilir ve hatırlatıcıları kurulur', (
      tester,
    ) async {
      final scheduler = _Scheduler();
      final saved = await pump(tester, scheduler);
      expect(find.text('Sana göre'), findsOneWidget);
      expect(find.text('Yeni bir şey dene'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('weekend-plan-choose-0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('weekend-plan-done')), findsOneWidget);
      expect(find.textContaining('3 etkinlik Kayıtlı listene'), findsOneWidget);
      expect(find.textContaining('3 hatırlatıcı kuruldu'), findsOneWidget);
      expect(await saved.ids(), {'fri-jazz', 'sat-exhibition', 'sun-symphony'});
      final reminders = await saved.reminders();
      expect(
        reminders['fri-jazz'],
        DateTime.utc(2026, 11, 27, 15),
        reason: 'etkinlikten 2 saat önce',
      );
      expect(scheduler.scheduled, hasLength(3));

      await tester.tap(find.byKey(const ValueKey('weekend-plan-open-saved')));
      await tester.pumpAndSettle();
      expect(find.text('Kayıtlı ekranı'), findsOneWidget);
    });

    testWidgets('bildirim izni yoksa etkinlikler yine kaydedilir', (
      tester,
    ) async {
      final scheduler = _Scheduler(granted: false);
      final saved = await pump(tester, scheduler);
      await tester.tap(find.byKey(const ValueKey('weekend-plan-choose-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 etkinlik Kayıtlı listene'), findsOneWidget);
      expect(find.textContaining('Bildirim izni verilmediği'), findsOneWidget);
      expect(await saved.ids(), {'fri-jazz', 'sat-exhibition'});
      expect(await saved.reminders(), isEmpty);
      expect(scheduler.scheduled, isEmpty);

      await tester.tap(find.text('Tamam'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('weekend-plan-chosen-1')),
        findsOneWidget,
      );
    });
  });
}
