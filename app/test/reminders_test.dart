import 'dart:async';

import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/events/presentation/venue_events_sheet.dart';
import 'package:event_map/features/reminders/application/reminders_provider.dart';
import 'package:event_map/features/reminders/data/reminder_scheduler.dart';
import 'package:event_map/features/reminders/domain/reminder_timing.dart';
import 'package:event_map/features/saved/application/saved_providers.dart';
import 'package:event_map/features/saved/data/saved_events_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _Scheduler implements ReminderScheduler {
  bool granted = true;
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

  int clears = 0;
  @override
  Future<void> clear() async {
    clears++;
    scheduled.clear();
  }
}

AppUser _user(String id) => AppUser(
  id: id,
  fullName: 'Kullanıcı $id',
  email: '$id@test.local',
  role: UserRole.user,
  onboardingCompleted: true,
  kvkkConsentAt: DateTime(2026, 11, 1),
);

/// Oturum değişimi stream'den yayınlanır (giriş, çıkış, hesap değişimi).
class _Auth implements AuthRepository {
  _Auth(this.user);
  AppUser? user;
  final _changes = StreamController<AppUser?>.broadcast();

  void emit(AppUser? next) {
    user = next;
    _changes.add(next);
  }

  @override
  Stream<AppUser?> authStateChanges() => _changes.stream;
  @override
  Future<AppUser?> currentUser() async => user;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Her hesabın kayıtları ayrı; Supabase'deki RLS gibi yalnızca oturumdaki
/// kullanıcınınkiler görünür.
class _AccountRepo implements SavedEventsRepository {
  _AccountRepo(this._auth);
  final _Auth _auth;
  final accounts = <String, DemoSavedEventsRepository>{};
  bool offline = false;

  DemoSavedEventsRepository get _current =>
      accounts.putIfAbsent(_auth.user!.id, DemoSavedEventsRepository.new);

  @override
  Future<Set<String>> ids() => _current.ids();
  @override
  Future<List<MapEvent>> list() => _current.list();
  @override
  Future<void> save(MapEvent event) => _current.save(event);
  @override
  Future<void> remove(String eventId) => _current.remove(eventId);
  @override
  Future<Map<String, DateTime>> reminders() async {
    if (offline) throw const SavedEventsFailure('çevrimdışı');
    return _current.reminders();
  }

  @override
  Future<void> setReminder(String eventId, DateTime? at) =>
      _current.setReminder(eventId, at);
}

final _now = DateTime.utc(2026, 11, 27, 7); // Cuma 10:00, İstanbul.

MapEvent _event({DateTime? start}) => MapEvent(
  id: 'caz',
  title: 'Açık Hava Caz Gecesi',
  startsAt: start ?? DateTime.utc(2026, 11, 28, 17), // Cumartesi 20:00.
  category: 'concert',
  venueId: 'v1',
  venueName: 'Kültürpark',
  lat: 38.43,
  lng: 27.14,
);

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

  group('Hatırlatma zamanı', () {
    test('öneri etkinlikten 2 saat öncedir', () {
      expect(
        ReminderTiming.suggest(_event(), _now),
        DateTime.utc(2026, 11, 28, 15),
      );
    });

    test('2 saat öncesi geçtiyse en erken uygun an, 5 dakikaya yuvarlanır', () {
      final soon = _event(start: _now.add(const Duration(minutes: 70)));
      final now = _now.add(const Duration(minutes: 2));
      expect(
        ReminderTiming.suggest(soon, now),
        DateTime.utc(2026, 11, 27, 7, 10),
      );
    });

    test('15 dakikadan az kalan etkinliğe hatırlatıcı önerilmez', () {
      expect(
        ReminderTiming.canRemind(
          _event(start: _now.add(const Duration(minutes: 10))),
          _now,
        ),
        isFalse,
      );
      expect(ReminderTiming.canRemind(_event(), _now), isTrue);
    });

    test('geçmiş ve etkinlik sonrası zaman reddedilir', () {
      final e = _event();
      expect(ReminderTiming.validate(_now, e, _now), isNotNull);
      expect(
        ReminderTiming.validate(
          e.startsAt.add(const Duration(minutes: 5)),
          e,
          _now,
        ),
        isNotNull,
      );
      expect(ReminderTiming.validate(e.startsAt, e, _now), isNull);
    });

    test('gün seçenekleri bugünden etkinlik gününe, en fazla bir hafta', () {
      expect(ReminderTiming.days(_event(), _now), [
        DateTime.utc(2026, 11, 26, 21), // 27 Kasım, İstanbul gün başı.
        DateTime.utc(2026, 11, 27, 21),
      ]);
      final far = _event(start: DateTime.utc(2026, 12, 20, 17));
      final days = ReminderTiming.days(far, _now);
      expect(days, hasLength(7));
      expect(days.last, DateTime.utc(2026, 12, 19, 21));
    });

    test('önce kalan süre okunur yazılır', () {
      final e = _event();
      expect(
        ReminderTiming.leadLabel(DateTime.utc(2026, 11, 28, 15), e),
        'Etkinlikten 2 saat önce',
      );
      expect(
        ReminderTiming.leadLabel(DateTime.utc(2026, 11, 27, 15), e),
        'Etkinlikten 1 gün 2 saat önce',
      );
      expect(
        ReminderTiming.leadLabel(DateTime.utc(2026, 11, 28, 16, 15), e),
        'Etkinlikten 45 dakika önce',
      );
    });

    test('bildirim kimliği kararlı ve pozitiftir', () {
      expect(reminderNotificationId('caz'), reminderNotificationId('caz'));
      expect(
        reminderNotificationId('caz'),
        isNot(reminderNotificationId('rock')),
      );
      expect(reminderNotificationId('caz'), greaterThanOrEqualTo(0));
    });
  });

  group('Hesaba bağlı hatırlatıcı', () {
    late _Auth auth;
    late _AccountRepo repo;
    late _Scheduler scheduler;

    ProviderContainer container() {
      final c = ProviderContainer(
        // Uygulamada hata sonrası otomatik yeniden deneme açık (bağlantı
        // gelince eşitlenir); testte hatanın kendisi görülsün.
        retry: (_, _) => null,
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          authRepositoryProvider.overrideWithValue(auth),
          savedEventsRepositoryProvider.overrideWithValue(repo),
          reminderSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      addTearDown(c.dispose);
      // Uygulama kökündeki gibi sağlayıcı canlı tutulur.
      c.listen(remindersProvider, (_, _) {});
      return c;
    }

    setUp(() {
      auth = _Auth(_user('ayse'));
      repo = _AccountRepo(auth);
      scheduler = _Scheduler();
    });

    test('kurulunca hesaba yazılır ve cihazda zamanlanır; kaldırınca ikisi de gider', () async {
      final c = container();
      await c.read(remindersProvider.future);
      await repo.save(_event());
      final at = DateTime.utc(2026, 11, 28, 15);
      expect(
        await c.read(remindersProvider.notifier).set(_event(), at),
        isTrue,
      );
      expect(await repo.reminders(), {'caz': at});
      expect(scheduler.scheduled[reminderNotificationId('caz')], at);

      await c.read(remindersProvider.notifier).remove('caz');
      expect(await repo.reminders(), isEmpty);
      expect(scheduler.scheduled, isEmpty);
    });

    test('izin verilmezse hesaba da cihaza da yazılmaz', () async {
      scheduler.granted = false;
      final c = container();
      await c.read(remindersProvider.future);
      await repo.save(_event());
      expect(
        await c
            .read(remindersProvider.notifier)
            .set(_event(), DateTime.utc(2026, 11, 28, 15)),
        isFalse,
      );
      expect(await repo.reminders(), isEmpty);
      expect(scheduler.scheduled, isEmpty);
    });

    test('girişte hesaptaki hatırlatıcılar cihazda yeniden kurulur', () async {
      // Yeni telefon: cihazda başka bir eski bildirim kalmış.
      scheduler.scheduled[99] = DateTime.utc(2026, 12, 1);
      await repo.save(_event());
      await repo.setReminder('caz', DateTime.utc(2026, 11, 28, 15));
      final past = _event(start: DateTime.utc(2026, 11, 26, 17));
      await repo.save(MapEvent.fromRow(_row('gecmis', past)));
      await repo.setReminder('gecmis', DateTime.utc(2026, 11, 26, 15));

      final c = container();
      expect(await c.read(remindersProvider.future), {
        'caz': DateTime.utc(2026, 11, 28, 15),
      });
      expect(scheduler.scheduled, {
        reminderNotificationId('caz'): DateTime.utc(2026, 11, 28, 15),
      });
    });

    test('çıkışta cihazdaki tüm bildirimler iptal edilir', () async {
      await repo.save(_event());
      await repo.setReminder('caz', DateTime.utc(2026, 11, 28, 15));
      final c = container();
      await c.read(remindersProvider.future);
      expect(scheduler.scheduled, hasLength(1));

      auth.emit(null);
      await pumpEventQueue();
      expect(await c.read(remindersProvider.future), isEmpty);
      expect(scheduler.scheduled, isEmpty);
      expect(scheduler.clears, 1);
    });

    test(
      'başka hesapla girilince yalnızca onun hatırlatıcıları kurulur',
      () async {
        await repo.save(_event());
        await repo.setReminder('caz', DateTime.utc(2026, 11, 28, 15));
        final c = container();
        await c.read(remindersProvider.future);

        auth.emit(null);
        await pumpEventQueue();
        auth.emit(_user('burak'));
        await pumpEventQueue();
        expect(await c.read(remindersProvider.future), isEmpty);
        expect(scheduler.scheduled, isEmpty);

        // Ayşe geri gelince kendi hatırlatıcısı yeniden kurulur.
        auth.emit(null);
        await pumpEventQueue();
        auth.emit(_user('ayse'));
        await pumpEventQueue();
        expect((await c.read(remindersProvider.future)).keys, ['caz']);
        expect(scheduler.scheduled.keys, [reminderNotificationId('caz')]);
      },
    );

    test('hesap okunamazsa cihazdaki bildirimlere dokunulmaz', () async {
      scheduler.scheduled[reminderNotificationId('caz')] = DateTime.utc(
        2026,
        11,
        28,
        15,
      );
      repo.offline = true;
      final c = container();
      await expectLater(c.read(remindersProvider.future), throwsA(anything));
      expect(scheduler.scheduled, hasLength(1));
    });
  });

  group('Kaydedince hatırlatıcı önerisi', () {
    Future<(ProviderContainer, _Scheduler)> pump(
      WidgetTester tester, {
      MapEvent? event,
    }) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scheduler = _Scheduler();
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          authRepositoryProvider.overrideWithValue(_Auth(_user('ayse'))),
          reminderSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      addTearDown(c.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(
            home: Scaffold(
              body: Center(child: SaveEventButton(event: event ?? _event())),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (c, scheduler);
    }

    testWidgets('evet denince 2 saat öncesi önerilir ve kurulur', (
      tester,
    ) async {
      final (c, scheduler) = await pump(tester);
      await tester.tap(find.byTooltip('Kaydet'));
      await tester.pumpAndSettle();
      expect(
        find.text('Sana etkinlikten önce hatırlatalım mı?'),
        findsOneWidget,
      );

      await tester.tap(find.text('Evet, hatırlat'));
      await tester.pumpAndSettle();
      expect(find.text('28 Kasım Cumartesi, 18:00'), findsOneWidget);
      expect(find.text('Etkinlikten 2 saat önce'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reminder-save')));
      await tester.pumpAndSettle();
      expect(
        scheduler.scheduled[reminderNotificationId('caz')],
        DateTime.utc(2026, 11, 28, 15),
      );
      expect(find.textContaining('Hatırlatıcı kuruldu'), findsOneWidget);
      expect(c.read(savedIdsProvider).value, {'caz'});
    });

    testWidgets('gün değiştirilince seçilen gün ve saat kurulur', (
      tester,
    ) async {
      final (_, scheduler) = await pump(tester);
      await tester.tap(find.byTooltip('Kaydet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Evet, hatırlat'));
      await tester.pumpAndSettle();
      expect(find.text('Yarın · Etkinlik'), findsOneWidget);

      await tester.tap(find.text('Bugün'));
      await tester.pumpAndSettle();
      expect(find.text('27 Kasım Cuma, 18:00'), findsOneWidget);
      expect(find.text('Etkinlikten 1 gün 2 saat önce'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reminder-save')));
      await tester.pumpAndSettle();
      expect(
        scheduler.scheduled[reminderNotificationId('caz')],
        DateTime.utc(2026, 11, 27, 15),
      );
    });

    testWidgets('hayır denince hatırlatıcı kurulmaz; kayıt kalır', (
      tester,
    ) async {
      final (c, scheduler) = await pump(tester);
      await tester.tap(find.byTooltip('Kaydet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Hayır, teşekkürler'));
      await tester.pumpAndSettle();
      expect(scheduler.scheduled, isEmpty);
      expect(c.read(savedIdsProvider).value, {'caz'});
    });

    testWidgets('kayıttan çıkarılınca hatırlatıcı iptal edilir', (
      tester,
    ) async {
      final (_, scheduler) = await pump(tester);
      await tester.tap(find.byTooltip('Kaydet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Evet, hatırlat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reminder-save')));
      await tester.pumpAndSettle();
      expect(scheduler.scheduled, hasLength(1));

      await tester.tap(find.byTooltip('Kayıttan çıkar'));
      await tester.pumpAndSettle();
      expect(scheduler.scheduled, isEmpty);
    });
    testWidgets('etkinlik bugünse gün seçimi gösterilmez, yalnızca saat', (
      tester,
    ) async {
      // İstanbul 10:00; etkinlik aynı gün 16:00.
      final today = _event(start: DateTime.utc(2026, 11, 27, 13));
      final (_, scheduler) = await pump(tester, event: today);
      await tester.tap(find.byTooltip('Kaydet'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Evet, hatırlat'));
      await tester.pumpAndSettle();
      expect(find.text('GÜN'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(
        find.text('Önerimiz etkinlikten 2 saat önce. İstersen saati değiştir.'),
        findsOneWidget,
      );
      expect(find.text('27 Kasım Cuma, 14:00'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reminder-save')));
      await tester.pumpAndSettle();
      expect(
        scheduler.scheduled[reminderNotificationId('caz')],
        DateTime.utc(2026, 11, 27, 11),
      );
    });
  });
}

Map<String, dynamic> _row(String id, MapEvent e) => {
  'id': id,
  'title': e.title,
  'starts_at': e.startsAt.toIso8601String(),
  'category': e.category,
  'venue_id': id,
  'venue_name': e.venueName,
  'lat': e.lat,
  'lng': e.lng,
};
