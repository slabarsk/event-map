import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/domain/app_user.dart';
import '../../events/application/events_providers.dart';
import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';
import '../../events/presentation/event_visuals.dart';
import '../application/weekend_plan_providers.dart';
import '../domain/weekend_planner.dart';

/// "Hafta sonumu planla": tercihlere göre birkaç plan; seçilen planın
/// etkinlikleri kaydedilir ve her birine hatırlatıcı kurulur.
class WeekendPlanScreen extends ConsumerStatefulWidget {
  const WeekendPlanScreen({super.key});

  @override
  ConsumerState<WeekendPlanScreen> createState() => _WeekendPlanScreenState();
}

class _WeekendPlanScreenState extends ConsumerState<WeekendPlanScreen> {
  /// Kaydedilmekte ya da kaydedilmiş planın sırası.
  int? _busy;
  int? _chosen;

  Future<void> _choose(int index, WeekendPlan plan) async {
    setState(() => _busy = index);
    try {
      final outcome = await ref.read(weekendPlanActionsProvider).choose(plan);
      if (!mounted) return;
      setState(() => _chosen = index);
      await _showOutcome(outcome);
    } catch (_) {
      if (mounted) {
        showMessage(context, 'Plan kaydedilemedi, tekrar dene.', error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _showOutcome(PlanOutcome outcome) {
    final lines = [
      outcome.saved == 0
          ? 'Etkinlikler zaten Kayıtlı listendeydi.'
          : '${outcome.saved} etkinlik Kayıtlı listene eklendi.',
      if (outcome.permissionDenied)
        'Bildirim izni verilmediği için hatırlatıcı kurulamadı. '
            'İzni ayarlardan açabilirsin.'
      else if (outcome.reminders > 0)
        '${outcome.reminders} hatırlatıcı kuruldu: her etkinlikten 2 saat önce.',
    ];
    return showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('weekend-plan-done'),
        title: const Text('Planın hazır'),
        content: Text(lines.join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Tamam'),
          ),
          FilledButton(
            key: const ValueKey('weekend-plan-open-saved'),
            onPressed: () {
              Navigator.pop(dialog);
              context.go(Routes.saved);
            },
            child: const Text('Kayıtlılara git'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).value;
    final plans = ref.watch(weekendPlansProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Geri',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.home),
        ),
        title: Text(trUpper('Hafta sonumu planla')),
      ),
      body: AuroraBackground(
        colors: AppColors.blobsFor(user?.role ?? UserRole.user),
        intensity: 0.6,
        child: SafeArea(
          child: switch (plans) {
            AsyncData(:final value) => ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                MaxWidth(
                  width: 560,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        value.isEmpty
                            ? 'Bu hafta sonu için tercihlerine uyan etkinlik '
                                  'bulamadık.'
                            : 'Tercihlerine göre ${value.length} plan. Birini '
                                  'seç; etkinlikleri kaydedip her birinden 2 '
                                  'saat önce hatırlatalım.',
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (value.isEmpty)
                        OutlinedButton.icon(
                          onPressed: () => context.go(Routes.settings),
                          icon: const Icon(Icons.tune_rounded),
                          label: const Text('Tercihlerimi düzenle'),
                        ),
                      for (final (i, plan) in value.indexed) ...[
                        _PlanCard(
                          index: i,
                          plan: plan,
                          busy: _busy == i,
                          chosen: _chosen == i,
                          enabled: _busy == null,
                          onChoose: () => _choose(i, plan),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            AsyncError() => Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Etkinlikler yüklenemedi.'),
                    TextButton(
                      onPressed: () => ref.invalidate(upcomingEventsProvider),
                      child: const Text('Tekrar dene'),
                    ),
                  ],
                ),
              ),
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}

class _PlanCard extends ConsumerWidget {
  const _PlanCard({
    required this.index,
    required this.plan,
    required this.busy,
    required this.chosen,
    required this.enabled,
    required this.onChoose,
  });
  final int index;
  final WeekendPlan plan;
  final bool busy;
  final bool chosen;
  final bool enabled;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final now = ref.read(clockProvider)();
    return GlassCard(
      key: ValueKey('weekend-plan-$index'),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(plan.title, style: text.titleMedium),
          const SizedBox(height: 2),
          Text(
            plan.pitch,
            style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
          ),
          const SizedBox(height: 12),
          for (final event in plan.stops) _Stop(event: event, now: now),
          const SizedBox(height: 4),
          Row(
            children: [
              const Icon(
                Icons.payments_outlined,
                size: 18,
                color: AppColors.inkSoft,
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(plan.costLine, style: text.bodySmall)),
            ],
          ),
          const SizedBox(height: 12),
          chosen
              ? FilledButton.tonalIcon(
                  key: ValueKey('weekend-plan-chosen-$index'),
                  onPressed: () => context.go(Routes.saved),
                  icon: const Icon(Icons.check_rounded),
                  label: const Text('Kaydedildi · Kayıtlılara git'),
                )
              : FilledButton.icon(
                  key: ValueKey('weekend-plan-choose-$index'),
                  onPressed: enabled ? onChoose : null,
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.event_available_rounded),
                  label: const Text('Bu planı seç'),
                ),
        ],
      ),
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop({required this.event, required this.now});
  final MapEvent event;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final category = eventCategoryOf(event.category);
    final badge = EventFormat.priceBadge(event);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => context.push(Routes.eventPath(event.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: category.color.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(category.icon, color: category.color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    EventFormat.when(event.startsAt, now: now),
                    style: text.labelMedium?.copyWith(color: AppColors.coral),
                  ),
                  Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall,
                  ),
                  Text(
                    [
                      event.venueName,
                      if (EventFormat.showsPrice(event))
                        [EventFormat.price(event), ?badge].join(' · '),
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
          ],
        ),
      ),
    );
  }
}
