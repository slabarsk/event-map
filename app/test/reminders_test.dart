import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/events/presentation/venue_events_sheet.dart';
import 'package:event_map/features/reminders/application/reminders_provider.dart';
import 'package:event_map/features/reminders/data/reminder_scheduler.dart';
import 'package:event_map/features/reminders/data/reminder_store.dart';
import 'package:event_map/features/reminders/domain/reminder_timing.dart';
import 'package:event_map/features/saved/application/saved_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _Scheduler implements ReminderScheduler {
  _Scheduler({this.granted = true});
  bool granted;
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

  group('Hatırlatıcı kaydı', () {
    ProviderContainer container(_Scheduler scheduler, ReminderStore store) {
      final c = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          reminderSchedulerProvider.overrideWithValue(scheduler),
          reminderStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test(
      'kurulunca bildirim zamanlanır ve saklanır; kaldırınca iptal',
      () async {
        final scheduler = _Scheduler();
        final store = MemoryReminderStore();
        final c = container(scheduler, store);
        final at = DateTime.utc(2026, 11, 28, 15);
        expect(
          await c.read(remindersProvider.notifier).set(_event(), at),
          isTrue,
        );
        expect(scheduler.scheduled[reminderNotificationId('caz')], at);
        expect((await store.load())['caz'], at);

        await c.read(remindersProvider.notifier).remove('caz');
        expect(scheduler.scheduled, isEmpty);
        expect(await store.load(), isEmpty);
      },
    );

    test('izin verilmezse hiçbir şey kaydedilmez', () async {
      final scheduler = _Scheduler(granted: false);
      final store = MemoryReminderStore();
      final c = container(scheduler, store);
      expect(
        await c
            .read(remindersProvider.notifier)
            .set(_event(), DateTime.utc(2026, 11, 28, 15)),
        isFalse,
      );
      expect(scheduler.scheduled, isEmpty);
      expect(await store.load(), isEmpty);
    });

    test('zamanı geçmiş hatırlatıcılar açılışta temizlenir', () async {
      final store = MemoryReminderStore();
      await store.save({
        'eski': DateTime.utc(2026, 11, 26),
        'caz': DateTime.utc(2026, 11, 28, 15),
      });
      final c = container(_Scheduler(), store);
      expect(await c.read(remindersProvider.future), {
        'caz': DateTime.utc(2026, 11, 28, 15),
      });
      expect((await store.load()).keys, ['caz']);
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
