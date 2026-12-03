import 'dart:async';

import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/data/local_auth_repository.dart';
import 'package:event_map/features/auth/data/supabase_auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/profile/presentation/delete_account_dialog.dart';
import 'package:event_map/features/reminders/application/reminders_provider.dart';
import 'package:event_map/features/reminders/data/reminder_scheduler.dart';
import 'package:event_map/features/saved/application/saved_providers.dart';
import 'package:event_map/features/saved/data/saved_events_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

final _now = DateTime.utc(2026, 12, 3, 9);

AppUser _user() => AppUser(
  id: 'ayse',
  fullName: 'Ayşe Test',
  email: 'ayse@test.local',
  role: UserRole.user,
  onboardingCompleted: true,
  kvkkConsentAt: DateTime(2026, 11, 1),
);

MapEvent _event() => MapEvent(
  id: 'caz',
  title: 'Açık Hava Caz Gecesi',
  startsAt: DateTime.utc(2026, 12, 5, 17),
  category: 'concert',
  venueId: 'v1',
  venueName: 'Kültürpark',
  lat: 38.43,
  lng: 27.14,
);

/// Supabase deposu gibi: silme başarılıysa oturum kapanır ve null yayınlanır.
class _Auth implements AuthRepository {
  _Auth(this.user);
  AppUser? user;
  final _changes = StreamController<AppUser?>.broadcast();

  /// Sıradaki deleteAccount çağrısının sonucu; null ise başarılı.
  final failures = <Object>[];
  Completer<void>? gate;
  int deleteCalls = 0;

  @override
  Stream<AppUser?> authStateChanges() => _changes.stream;
  @override
  Future<AppUser?> currentUser() async => user;

  @override
  Future<void> deleteAccount() async {
    deleteCalls++;
    await gate?.future;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    user = null;
    _changes.add(null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Scheduler extends NoopReminderScheduler {
  final scheduled = <int, DateTime>{};
  int clears = 0;

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async => scheduled[id] = at;

  @override
  Future<void> cancelPending() async => scheduled.clear();

  @override
  Future<void> clear() async {
    clears++;
    scheduled.clear();
  }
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

  group('delete-account hata mesajları', () {
    String message(Object e) =>
        SupabaseAuthRepository.deleteAccountErrorMessage(e);

    test('401: oturum sona ermiş, hesap silinmedi', () {
      expect(
        message(const FunctionException(status: 401)),
        allOf(contains('Oturumun sona ermiş'), contains('silinmedi')),
      );
    });

    test('sunucu hatası: tekrar dene, veriler duruyor', () {
      expect(
        message(const FunctionException(status: 500)),
        allOf(contains('tekrar dene'), contains('Verilerin olduğu gibi')),
      );
    });

    test('ağ hatası: bağlantıyı kontrol et', () {
      expect(
        message(TimeoutException('bağlantı yok')),
        contains('İnternet bağlantını kontrol'),
      );
    });
  });

  group('Hesap silme sonrası cihaz', () {
    late _Auth auth;
    late _Scheduler scheduler;
    late DemoSavedEventsRepository saved;

    ProviderContainer container() {
      final c = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          authRepositoryProvider.overrideWithValue(auth),
          savedEventsRepositoryProvider.overrideWithValue(saved),
          reminderSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      addTearDown(c.dispose);
      // Uygulama kökündeki gibi canlı tutulur (bkz. app.dart).
      c.listen(remindersProvider, (_, _) {});
      return c;
    }

    setUp(() async {
      auth = _Auth(_user());
      scheduler = _Scheduler();
      saved = DemoSavedEventsRepository();
      await saved.save(_event());
      await saved.setReminder('caz', DateTime.utc(2026, 12, 5, 15));
    });

    test('oturum kapanır ve bekleyen hatırlatıcılar iptal edilir', () async {
      final c = container();
      await c.read(remindersProvider.future);
      expect(scheduler.scheduled, hasLength(1));

      await c.read(authControllerProvider.notifier).deleteAccount();
      await pumpEventQueue();

      expect(c.read(authControllerProvider).value, isNull);
      expect(await c.read(remindersProvider.future), isEmpty);
      expect(scheduler.scheduled, isEmpty);
      expect(scheduler.clears, 1);
    });

    test('silme başarısız olursa oturum ve hatırlatıcılar kalır', () async {
      auth.failures.add(const AuthFailure('Hesabın şu an silinemedi.'));
      final c = container();
      await c.read(remindersProvider.future);

      await expectLater(
        c.read(authControllerProvider.notifier).deleteAccount(),
        throwsA(isA<AuthFailure>()),
      );
      await pumpEventQueue();

      expect(c.read(authControllerProvider).value?.id, 'ayse');
      expect(scheduler.scheduled, hasLength(1));
      expect(scheduler.clears, 0);
    });
  });

  group('Demo modu', () {
    test('silinen hesapla tekrar giriş yapılamaz', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = LocalAuthRepository(await SharedPreferences.getInstance());
      await repo.signUp(
        fullName: 'Ayşe',
        email: 'ayse@test.local',
        password: 'gizli-sifre',
        role: UserRole.user,
      );
      await repo.deleteAccount();

      expect(await repo.currentUser(), isNull);
      await expectLater(
        repo.signIn(
          email: 'ayse@test.local',
          password: 'gizli-sifre',
          role: UserRole.user,
        ),
        throwsA(isA<AuthFailure>()),
      );
    });
  });

  group('Hesabımı sil diyaloğu', () {
    late _Auth auth;
    late _Scheduler scheduler;

    Future<(ProviderContainer, GoRouter)> pump(WidgetTester tester) async {
      final saved = DemoSavedEventsRepository();
      final container = ProviderContainer(
        overrides: [
          clockProvider.overrideWithValue(() => _now),
          authRepositoryProvider.overrideWithValue(auth),
          savedEventsRepositoryProvider.overrideWithValue(saved),
          reminderSchedulerProvider.overrideWithValue(scheduler),
        ],
      );
      addTearDown(container.dispose);
      container.listen(remindersProvider, (_, _) {});
      await container.read(authControllerProvider.future);

      // Uygulamadaki router'ın oturum kuralı: kullanıcı yoksa karşılama.
      final refresh = ValueNotifier(0);
      addTearDown(refresh.dispose);
      container.listen(authControllerProvider, (_, _) => refresh.value++);
      final router = GoRouter(
        initialLocation: '/profile',
        refreshListenable: refresh,
        redirect: (_, state) {
          final signedIn = container.read(authControllerProvider).value != null;
          if (!signedIn && state.uri.path != '/welcome') return '/welcome';
          return null;
        },
        routes: [
          GoRoute(
            path: '/profile',
            builder: (context, _) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showDeleteAccountDialog(context),
                  child: const Text('Hesabımı sil'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/welcome',
            builder: (_, _) => const Scaffold(body: Text('Karşılama')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      return (container, router);
    }

    setUp(() {
      auth = _Auth(_user());
      scheduler = _Scheduler();
    });

    testWidgets('Vazgeç hesabı silmez', (tester) async {
      final (_, router) = await pump(tester);
      await tester.tap(find.text('Hesabımı sil'));
      await tester.pumpAndSettle();
      expect(find.text('Hesabını silmek istiyor musun?'), findsOneWidget);

      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();
      expect(auth.deleteCalls, 0);
      expect(find.text('Hesabını silmek istiyor musun?'), findsNothing);
      expect(router.state.uri.path, '/profile');
    });

    testWidgets(
      'hata diyalogda gösterilir; tekrar denenince silinir ve karşılamaya dönülür',
      (tester) async {
        auth.failures.add(
          const AuthFailure('Sunucuya ulaşılamadı. Hesabın silinmedi.'),
        );
        final (container, router) = await pump(tester);
        await tester.tap(find.text('Hesabımı sil'));
        await tester.pumpAndSettle();

        // İlk deneme: beklerken düğmeler kilitli, sonra hata görünür.
        auth.gate = Completer<void>();
        await tester.tap(find.text('Kalıcı olarak sil'));
        await tester.pump();
        expect(find.bySemanticsLabel('Hesap siliniyor'), findsOneWidget);
        final cancel = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Vazgeç'),
        );
        expect(cancel.onPressed, isNull);
        auth.gate!.complete();
        auth.gate = null;
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('delete-account-error')),
          findsOneWidget,
        );
        expect(
          find.text('Sunucuya ulaşılamadı. Hesabın silinmedi.'),
          findsOneWidget,
        );
        expect(router.state.uri.path, '/profile');
        expect(container.read(authControllerProvider).value, isNotNull);

        // İkinci deneme başarılı.
        await tester.tap(find.text('Tekrar dene'));
        await tester.pumpAndSettle();

        expect(auth.deleteCalls, 2);
        expect(container.read(authControllerProvider).value, isNull);
        expect(router.state.uri.path, '/welcome');
        expect(find.text('Karşılama'), findsOneWidget);
        expect(find.text('Hesabını silmek istiyor musun?'), findsNothing);
        expect(
          find.text('Hesabın ve verilerin kalıcı olarak silindi.'),
          findsOneWidget,
        );
        expect(scheduler.clears, 1);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
