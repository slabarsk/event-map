import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';
import '../../auth/domain/app_user.dart';
import '../../onboarding/presentation/user_steps.dart';

/// Ana sayfadaki zilin açtığı ekran. Henüz bildirim gönderen bir servis
/// olmadığından gelen kutusu boş durumdadır; tercihler anında kaydedilir.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  /// Kayıt sürerken anahtarlar beklemeden yeni değeri gösterir.
  UserPreferences? _pending;

  Future<void> _update(AppUser user, UserPreferences prefs) async {
    setState(() => _pending = prefs);
    try {
      await ref
          .read(authControllerProvider.notifier)
          .save(user.copyWith(preferences: prefs));
    } on AuthFailure catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted && identical(_pending, prefs)) {
        setState(() => _pending = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).value;
    if (user == null) return const Scaffold();
    final prefs = _pending ?? user.preferences;
    final anyOn = prefs.notifyWeekend || prefs.notifyNearby;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Geri',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.home),
        ),
        title: Text(trUpper('Bildirimler')),
      ),
      body: AuroraBackground(
        colors: AppColors.blobsFor(user.role),
        intensity: 0.6,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            child: MaxWidth(
              width: 560,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GlassCard(
                    key: const ValueKey('notifications-empty'),
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                    child: Column(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: const BoxDecoration(
                            color: AppColors.coralSoft,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            anyOn
                                ? Icons.notifications_none_rounded
                                : Icons.notifications_off_outlined,
                            color: AppColors.coral,
                            size: 30,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Henüz bildirim yok',
                          style: text.titleMedium,
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          anyOn
                              ? 'Seçtiğin konularda yeni bir şey olunca burada görünecek.'
                              : 'Tüm bildirimlerin kapalı. Aşağıdan açabilirsin.',
                          style: text.bodyMedium?.copyWith(
                            color: AppColors.inkSoft,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 28),
                  const SectionLabel('Bildirim tercihleri'),
                  SurfaceCard(
                    child: NotificationToggles(
                      prefs: prefs,
                      onChanged: (p) => _update(user, p),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
