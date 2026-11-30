import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/notifications/presentation/notifications_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

class _Auth implements AuthRepository {
  AppUser user = AppUser(
    id: 'user',
    fullName: 'Deniz Test',
    email: 'deniz@test.local',
    role: UserRole.user,
    onboardingCompleted: true,
    kvkkConsentAt: DateTime(2026, 11, 1),
  );
  final saved = <UserPreferences>[];

  @override
  Stream<AppUser?> authStateChanges() => const Stream.empty();
  @override
  Future<AppUser?> currentUser() async => user;
  @override
  Future<AppUser> updateProfile(AppUser next) async {
    saved.add(next.preferences);
    return user = next;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if ('${details.exception}'.contains('GoogleFonts')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  });

  Future<_Auth> pump(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _Auth();
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
    );
    addTearDown(container.dispose);
    await container.read(authControllerProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: NotificationsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return auth;
  }

  testWidgets('boş gelen kutusu ve tercihler gösterilir', (tester) async {
    await pump(tester);
    expect(find.text('Henüz bildirim yok'), findsOneWidget);
    expect(find.text('Hafta sonu önerileri'), findsOneWidget);
    expect(find.text('Yakınımda yeni etkinlik'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tercih değişince kaydet beklemeden profile yazılır', (
    tester,
  ) async {
    final auth = await pump(tester);
    await tester.tap(find.text('Yakınımda yeni etkinlik'));
    await tester.pumpAndSettle();
    expect(auth.saved.single.notifyNearby, isTrue);
    expect(auth.user.preferences.notifyWeekend, isTrue);

    await tester.tap(find.text('Yakınımda yeni etkinlik'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hafta sonu önerileri'));
    await tester.pumpAndSettle();
    expect(auth.user.preferences.notifyNearby, isFalse);
    expect(auth.user.preferences.notifyWeekend, isFalse);
    expect(
      find.text('Tüm bildirimlerin kapalı. Aşağıdan açabilirsin.'),
      findsOneWidget,
    );
  });
}
