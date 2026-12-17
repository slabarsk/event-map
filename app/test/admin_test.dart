import 'package:event_map/core/router/app_router.dart';
import 'package:event_map/features/events/presentation/event_detail_screen.dart';
import 'package:event_map/core/theme/app_theme.dart';
import 'package:event_map/features/admin/application/admin_providers.dart';
import 'package:event_map/features/admin/data/admin_repository.dart';
import 'package:event_map/features/admin/presentation/admin_login_screen.dart';
import 'package:event_map/features/admin/domain/admin_user.dart';
import 'package:event_map/features/admin/presentation/applications_screen.dart';
import 'package:event_map/features/admin/presentation/application_detail_screen.dart';
import 'package:event_map/features/admin/presentation/users_screen.dart';
import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

/// Sabit bir kullanıcıyla oturum açmış gibi davranan auth.
class _FakeAuth implements AuthRepository {
  _FakeAuth(this.user);
  final AppUser? user;

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();
  @override
  Future<AppUser?> currentUser() async => user;
  int signOuts = 0;

  @override
  Future<void> signOut() async => signOuts++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppUser _user(UserRole role) => AppUser(
  id: 'u-${role.name}',
  email: '${role.name}@test.local',
  fullName: 'Test ${role.name}',
  role: role,
  onboardingCompleted: true,
  kvkkConsentAt: DateTime(2026, 11, 1),
);

class _Harness {
  _Harness(
    this.tester, {
    AppUser? user,
    bool loggedIn = true,
    this.adminOnly = false,
    DemoAdminRepository? repo,
    this.size = const Size(1280, 900),
  }) : repo = repo ?? DemoAdminRepository(),
       auth = _FakeAuth(loggedIn ? user ?? _user(UserRole.admin) : null);

  final WidgetTester tester;
  final DemoAdminRepository repo;
  final _FakeAuth auth;
  final bool adminOnly;
  final Size size;
  late final ProviderContainer container;

  GoRouter get router => container.read(routerProvider);

  Future<void> pump(String location) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    container = ProviderContainer(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        adminRepositoryProvider.overrideWithValue(repo),
        adminOnlyProvider.overrideWithValue(adminOnly),
      ],
    );
    addTearDown(container.dispose);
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
    router.go(location);
    await tester.pumpAndSettle();
  }

  String get location =>
      router.routerDelegate.currentConfiguration.uri.toString();
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('tr');
  });

  // Google Fonts testte ağdan font indiremez; bu hatalar ekranı etkilemez.
  setUp(() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if ('${details.exception}'.contains('GoogleFonts')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  });

  group('erişim', () {
    testWidgets('giriş yapmamış kullanıcı admin girişine yönlenir', (
      tester,
    ) async {
      final h = _Harness(tester, loggedIn: false);
      await h.pump(Routes.admin);
      expect(find.byType(AdminLoginScreen), findsOneWidget);
      expect(h.location, Routes.adminLogin);
    });

    testWidgets('normal kullanıcı paneli açamaz, ana sayfaya yönlenir', (
      tester,
    ) async {
      final h = _Harness(tester, user: _user(UserRole.user));
      await h.pump('/admin');
      expect(find.byType(ApplicationsScreen), findsNothing);
      expect(h.location, Routes.home);
    });

    testWidgets('organizatör paneli açamaz', (tester) async {
      final h = _Harness(tester, user: _user(UserRole.organizer));
      await h.pump('/admin/applications/demo-1');
      expect(find.byType(ApplicationDetailScreen), findsNothing);
      expect(h.location, Routes.home);
    });

    testWidgets('admin açılışta panele gider', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.splash);
      expect(find.byType(ApplicationsScreen), findsOneWidget);
      expect(h.location, Routes.admin);
    });
  });

  group('paylaşılan etkinlik bağlantısı', () {
    testWidgets(
      'oturum olmadan etkinlik sayfası açılır, diğerleri karşılamaya',
      (tester) async {
        final h = _Harness(tester, loggedIn: false);
        await h.pump(Routes.eventPath('e1'));
        expect(find.byType(EventDetailScreen), findsOneWidget);
        expect(h.location, '/event/e1');

        h.router.go(Routes.map);
        await tester.pumpAndSettle();
        expect(h.location, Routes.welcome);
      },
    );

    testWidgets('admin-only derlemede etkinlik sayfası da admin girişine', (
      tester,
    ) async {
      final h = _Harness(tester, loggedIn: false, adminOnly: true);
      await h.pump(Routes.eventPath('e1'));
      expect(h.location, Routes.adminLogin);
    });
  });

  group('admin-only derleme', () {
    testWidgets('uygulama rotaları admin girişine gider', (tester) async {
      final h = _Harness(tester, loggedIn: false, adminOnly: true);
      await h.pump(Routes.welcome);
      expect(find.byType(AdminLoginScreen), findsOneWidget);
      expect(h.location, Routes.adminLogin);
    });

    testWidgets('admin olmayan oturum kapatılır ve uyarı gösterilir', (
      tester,
    ) async {
      final h = _Harness(tester, user: _user(UserRole.user), adminOnly: true);
      await h.pump(Routes.home);

      expect(find.byType(AdminLoginScreen), findsOneWidget);
      expect(h.auth.signOuts, 1);
      expect(
        find.text('Bu hesabın yönetim paneline erişim yetkisi yok.'),
        findsOneWidget,
      );
    });

    testWidgets('admin uygulama rotasından panele yönlenir', (tester) async {
      final h = _Harness(tester, adminOnly: true);
      await h.pump(Routes.map);
      expect(find.byType(ApplicationsScreen), findsOneWidget);
      expect(h.location, Routes.admin);
    });
  });

  group('başvuru listesi', () {
    testWidgets('varsayılan olarak bekleyen başvurular listelenir', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(Routes.admin);

      expect(find.text('Deniz Kaya'), findsOneWidget);
      expect(find.text('Alsancak Sahne'), findsOneWidget);
      expect(find.text('Ece Arslan'), findsOneWidget);
      expect(find.text('Mert Demir'), findsNothing);
      expect(find.text('17 Kas 2026, 14:20'), findsOneWidget);
    });

    testWidgets('durum filtresi onaylananları ve boş durumu gösterir', (
      tester,
    ) async {
      final h = _Harness(tester);
      await h.pump(Routes.admin);

      await tester.tap(find.text('Onaylanan'));
      await tester.pumpAndSettle();
      expect(h.location, '/admin?durum=approved');
      expect(find.text('Mert Demir'), findsOneWidget);
      expect(find.text('Deniz Kaya'), findsNothing);

      await tester.tap(find.text('Reddedilen'));
      await tester.pumpAndSettle();
      expect(find.text('Reddedilen başvuru yok'), findsOneWidget);
    });

    testWidgets('satıra tıklayınca detay açılır', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.admin);

      await tester.tap(find.byKey(const ValueKey('application-demo-1')));
      await tester.pumpAndSettle();

      expect(find.byType(ApplicationDetailScreen), findsOneWidget);
      expect(find.text('Mekân'), findsOneWidget);
      expect(find.text('@alsancaksahne'), findsOneWidget);
      expect(find.text('organizator-demo-1@ornek.test'), findsOneWidget);
      expect(find.text('Konser'), findsOneWidget);
    });
  });

  group('başvuru detayı', () {
    testWidgets('onay diyaloğu onaylanınca başvuru onaylanır', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminApplication('demo-1'));

      await tester.tap(find.byKey(const ValueKey('decide-approved')));
      await tester.pumpAndSettle();
      expect(find.text('Başvuru onaylansın mı?'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm-decision')));
      await tester.pumpAndSettle();

      expect(
        (await h.repo.application('demo-1'))!.status,
        OrganizerStatus.approved,
      );
      expect(find.text('Başvuru onaylandı.'), findsOneWidget);
      expect(find.text('Onaylandı'), findsOneWidget);
      // Onaylı başvuruda yalnızca geri alma (Reddet) kalır.
      expect(find.byKey(const ValueKey('decide-approved')), findsNothing);
      expect(find.byKey(const ValueKey('decide-rejected')), findsOneWidget);
    });

    testWidgets('red diyaloğunda vazgeçince durum değişmez', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminApplication('demo-2'));

      await tester.tap(find.byKey(const ValueKey('decide-rejected')));
      await tester.pumpAndSettle();
      expect(find.text('Başvuru reddedilsin mi?'), findsOneWidget);

      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      expect(
        (await h.repo.application('demo-2'))!.status,
        OrganizerStatus.pending,
      );
    });

    testWidgets('red onaylanınca başvuru reddedilir', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminApplication('demo-2'));

      await tester.tap(find.byKey(const ValueKey('decide-rejected')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-decision')));
      await tester.pumpAndSettle();

      expect(
        (await h.repo.application('demo-2'))!.status,
        OrganizerStatus.rejected,
      );
      expect(find.text('Başvuru reddedildi.'), findsOneWidget);
    });

    testWidgets('bilinmeyen başvuru için bulunamadı mesajı', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminApplication('yok'));
      expect(find.text('Başvuru bulunamadı'), findsOneWidget);
    });
  });

  group('kullanıcılar', () {
    testWidgets('admin kayıtlı kullanıcıları listeler', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminUsers);

      expect(find.byType(UsersScreen), findsOneWidget);
      expect(find.text('Zeynep Aydın'), findsOneWidget);
      expect(find.text('zeynep@ornek.test'), findsOneWidget);
      expect(find.text('Can Öztürk'), findsOneWidget);
      // Adı olmayan hesap e-postasıyla tanınır.
      expect(find.text('İsim girilmemiş'), findsOneWidget);
      expect(find.text('misafir@ornek.test'), findsOneWidget);
      expect(find.text('28 Kas 2026, 19:10'), findsOneWidget);
      expect(find.text('3 kullanıcı'), findsOneWidget);
      // Onboarding'i bitirenler ve bitirmeyenler ayrı etiketlenir.
      expect(find.text('Tamamlandı'), findsNWidgets(2));
      expect(find.text('Bekliyor'), findsOneWidget);
    });

    testWidgets('yan menüden Kullanıcılar sayfasına geçilir', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.admin);

      await tester.tap(find.text('Kullanıcılar'));
      await tester.pumpAndSettle();

      expect(h.location, Routes.adminUsers);
      expect(find.byType(UsersScreen), findsOneWidget);
    });

    testWidgets('arama ad ve e-postaya göre süzer', (tester) async {
      final h = _Harness(tester);
      await h.pump(Routes.adminUsers);

      await tester.enterText(find.byKey(const ValueKey('users-search')), 'zey');
      await tester.pumpAndSettle();
      expect(find.text('Zeynep Aydın'), findsOneWidget);
      expect(find.text('Can Öztürk'), findsNothing);
      expect(find.text('1 eşleşme'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('users-search')),
        'MISAFIR@',
      );
      await tester.pumpAndSettle();
      expect(find.text('misafir@ornek.test'), findsOneWidget);
      expect(find.text('Zeynep Aydın'), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('users-search')), 'yok');
      await tester.pumpAndSettle();
      expect(find.text('Aramayla eşleşen kullanıcı yok'), findsOneWidget);
    });

    testWidgets('kullanıcı yoksa boş durum gösterilir', (tester) async {
      final h = _Harness(
        tester,
        repo: _StubUsersRepository(const AdminUsers(items: [], total: 0)),
      );
      await h.pump(Routes.adminUsers);
      expect(find.text('Henüz kayıtlı kullanıcı yok'), findsOneWidget);
    });

    testWidgets('sunucu sınırı uygulandıysa toplam sayı belirtilir', (
      tester,
    ) async {
      final h = _Harness(
        tester,
        repo: _StubUsersRepository(
          AdminUsers(
            items: [
              AdminUser(
                id: 'x',
                fullName: 'Ada Lovelace',
                email: 'ada@ornek.test',
                onboardingCompleted: true,
                createdAt: DateTime(2026, 11, 1),
              ),
            ],
            total: 1234,
          ),
        ),
      );
      await h.pump(Routes.adminUsers);
      expect(
        find.text('Toplam 1234 kullanıcı, en yeni 1 tanesi gösteriliyor'),
        findsOneWidget,
      );
    });

    testWidgets('yükleme hatası mesajla ve tekrar dene ile gösterilir', (
      tester,
    ) async {
      final repo = _StubUsersRepository.failing(
        const AdminFailure('Bu işlem için admin yetkisi gerekiyor.'),
      );
      final h = _Harness(tester, repo: repo);
      await h.pump(Routes.adminUsers);

      expect(find.text('Kullanıcılar yüklenemedi'), findsOneWidget);
      expect(
        find.text('Bu işlem için admin yetkisi gerekiyor.'),
        findsOneWidget,
      );

      // Sunucu düzelince "Tekrar dene" listeyi getirir.
      repo.failure = null;
      repo.result = const AdminUsers(items: [], total: 0);
      await tester.tap(find.text('Tekrar dene'));
      await tester.pumpAndSettle();
      expect(find.text('Henüz kayıtlı kullanıcı yok'), findsOneWidget);
    });

    testWidgets('normal kullanıcı ve organizatör sayfayı açamaz', (
      tester,
    ) async {
      for (final role in [UserRole.user, UserRole.organizer]) {
        final h = _Harness(tester, user: _user(role));
        await h.pump(Routes.adminUsers);
        expect(find.byType(UsersScreen), findsNothing, reason: role.name);
        expect(h.location, Routes.home, reason: role.name);
      }
    });

    testWidgets('giriş yapmamış kullanıcı admin girişine yönlenir', (
      tester,
    ) async {
      final h = _Harness(tester, loggedIn: false);
      await h.pump(Routes.adminUsers);
      expect(find.byType(UsersScreen), findsNothing);
      expect(h.location, Routes.adminLogin);
    });

    testWidgets('telefon genişliğinde menü sığar ve sayfa açılır', (
      tester,
    ) async {
      final h = _Harness(tester, size: const Size(390, 844));
      await h.pump(Routes.admin);
      // Aktif menü etiketini gösterir, diğerleri simge olarak kalır.
      expect(find.text('Başvurular'), findsOneWidget);
      expect(find.text('Kullanıcılar'), findsNothing);

      await tester.tap(find.byTooltip('Kullanıcılar'));
      await tester.pumpAndSettle();

      expect(h.location, Routes.adminUsers);
      expect(find.text('zeynep@ornek.test'), findsOneWidget);
      expect(find.text('Kullanıcılar'), findsOneWidget);
      expect(find.text('Başvurular'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

/// Kullanıcı listesini sabit bir sonuçla ya da hatayla döndüren repository.
class _StubUsersRepository extends DemoAdminRepository {
  _StubUsersRepository(AdminUsers this.result) : failure = null;
  _StubUsersRepository.failing(AdminFailure this.failure) : result = null;

  AdminUsers? result;
  AdminFailure? failure;

  @override
  Future<AdminUsers> users() async {
    final f = failure;
    if (f != null) throw f;
    return result!;
  }
}
