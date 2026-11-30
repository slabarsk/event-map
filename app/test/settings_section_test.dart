import 'package:event_map/core/router/app_router.dart';
import 'package:event_map/features/auth/application/auth_controller.dart';
import 'package:event_map/features/auth/data/auth_repository.dart';
import 'package:event_map/features/auth/domain/app_user.dart';
import 'package:event_map/features/onboarding/presentation/user_steps.dart';
import 'package:event_map/features/profile/presentation/settings_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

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
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);
  setUp(() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if ('${details.exception}'.contains('GoogleFonts')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  });

  Future<void> pump(WidgetTester tester, SettingsSection section) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [authRepositoryProvider.overrideWithValue(_Auth())],
    );
    addTearDown(container.dispose);
    await container.read(authControllerProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: SettingsScreen(section: section)),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('bölüm adresi ve geri okunması', () {
    expect(
      Routes.settingsSection(SettingsSection.budget),
      '/profile/settings?bolum=butce',
    );
    expect(Routes.settingsSection(SettingsSection.all), '/profile/settings');
    expect(SettingsSection.fromSlug('bolge'), SettingsSection.location);
    expect(SettingsSection.fromSlug('yok'), SettingsSection.all);
    expect(SettingsSection.fromSlug(null), SettingsSection.all);
  });

  testWidgets('tek bölüm açılınca yalnızca o bölüm gösterilir', (tester) async {
    await pump(tester, SettingsSection.budget);
    expect(find.byType(BudgetPicker), findsOneWidget);
    expect(find.byType(CategoryPicker), findsNothing);
    expect(find.byType(DistrictPicker), findsNothing);
    expect(find.byType(NotificationToggles), findsNothing);
    expect(find.text('Ad soyad'), findsNothing);

    await pump(tester, SettingsSection.location);
    expect(find.byType(DistrictPicker), findsOneWidget);
    expect(find.byType(RadiusPicker), findsOneWidget);
    expect(find.byType(BudgetPicker), findsNothing);
    expect(find.text('BÖLGE VE MESAFE'), findsOneWidget);
  });

  testWidgets('bölümsüz açılınca tüm ayarlar gösterilir', (tester) async {
    await pump(tester, SettingsSection.all);
    expect(find.text('Ad soyad'), findsOneWidget);
    expect(find.byType(CategoryPicker), findsOneWidget);
    expect(find.text('PROFİL AYARLARI'), findsOneWidget);
  });
}
