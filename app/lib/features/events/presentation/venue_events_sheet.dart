import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/catalog.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/common.dart';
import '../application/events_providers.dart';
import '../../reminders/application/reminders_provider.dart';
import '../../reminders/domain/reminder_timing.dart';
import '../../reminders/presentation/reminder_sheet.dart';
import '../../saved/application/saved_providers.dart';
import '../domain/event.dart';
import '../domain/event_format.dart';
import 'event_visuals.dart';

/// Pine dokununca açılan alt sayfa: mekân ve oradaki yaklaşan etkinlikler.
class VenueEventsSheet extends StatelessWidget {
  const VenueEventsSheet({super.key, required this.group, required this.now});
  final VenueGroup group;
  final DateTime now;

  static Future<void> show(BuildContext context, VenueGroup group) {
    return showModalBottomSheet<void>(
      context: context,
      // Alt menünün üstünde açılsın; yoksa son kart menünün arkasında kalır.
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VenueEventsSheet(group: group, now: DateTime.now()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final address = group.first.venueAddress;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: group.events.length > 1 ? 0.6 : 0.45,
      minChildSize: 0.3,
      maxChildSize: 0.92,
      builder: (context, scroll) => Container(
        decoration: const BoxDecoration(
          color: AppColors.background,
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: MaxWidth(
          width: 560,
          child: ListView(
            controller: scroll,
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              32 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(group.venueName, style: AppTheme.display(22)),
              if (address != null) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(
                      Icons.place_outlined,
                      size: 16,
                      color: AppColors.inkSoft,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        address,
                        style: text.bodySmall?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              for (final e in group.events) ...[
                EventCard(event: e, now: now),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class EventCard extends StatelessWidget {
  const EventCard({
    super.key,
    required this.event,
    required this.now,
    this.showVenue = false,
    this.footer,
    this.onTap,
  });
  final MapEvent event;
  final DateTime now;

  /// Karta dokununca ne olacağı; verilmezse etkinlik detay sayfası açılır.
  final VoidCallback? onTap;

  /// Mekân sayfası dışındaki listelerde (arama, kayıtlı) mekân adı da yazılır.
  final bool showVenue;

  /// Alt satırın sağında, etkinliğe ait ek eylem (ör. kayıtlıda hatırlatıcı).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final cat = eventCategoryOf(event.category);
    final badge = EventFormat.priceBadge(event);
    final registration = EventFormat.registrationBadge(event);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: ValueKey('event-card-${event.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap ?? () => context.push(Routes.eventPath(event.id)),
        child: _card(context, text, cat, badge, registration),
      ),
    );
  }

  Widget _card(
    BuildContext context,
    TextTheme text,
    EventCategory cat,
    String? badge,
    String? registration,
  ) {
    return GlassCard(
      padding: const EdgeInsets.all(16),
      radius: 24,
      opacity: 0.85,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: cat.color.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(cat.icon, color: cat.color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(event.title, style: text.titleMedium),
                    Text(
                      '${cat.label} · ${EventFormat.when(event.startsAt, now: now)}',
                      style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
                    ),
                    if (showVenue)
                      Text(
                        [
                          event.venueName,
                          ?EventFormat.distance(event.distanceM),
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                  ],
                ),
              ),
              SaveEventButton(event: event),
            ],
          ),
          if (event.description case final d? when d.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(d, style: text.bodyMedium),
          ],
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (EventFormat.showsPrice(event)) PriceTag(event: event),
                    if (badge != null)
                      PriceBadge(label: badge, status: event.priceStatus),
                    if (registration != null)
                      RegistrationBadge(label: registration),
                    if (event.pending) const PendingBadge(),
                    if (event.sourceCount > 1)
                      Text(
                        '${event.sourceCount} kaynak',
                        style: text.labelSmall?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                  ],
                ),
              ),
              if (footer case final footer?) ...[
                const SizedBox(width: 8),
                footer,
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Etkinliği kaydet / kayıttan çıkar.
class SaveEventButton extends ConsumerWidget {
  const SaveEventButton({super.key, required this.event});
  final MapEvent event;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved =
        ref.watch(savedIdsProvider).value?.contains(event.id) ?? false;
    return IconButton(
      tooltip: saved ? 'Kayıttan çıkar' : 'Kaydet',
      isSelected: saved,
      icon: const Icon(Icons.bookmark_border_rounded),
      selectedIcon: const Icon(Icons.bookmark_rounded, color: AppColors.coral),
      onPressed: () async {
        try {
          final nowSaved = await ref
              .read(savedIdsProvider.notifier)
              .toggle(event);
          if (!context.mounted) return;
          if (!nowSaved) {
            // Hesaptaki hatırlatıcı satırla birlikte silindi; cihazdaki de
            // iptal edilir.
            await ref.read(remindersProvider.notifier).forget(event.id);
            if (context.mounted) showMessage(context, 'Kayıttan çıkarıldı');
            return;
          }
          if (ReminderTiming.canRemind(event, ref.read(clockProvider)())) {
            await ReminderSheet.offer(context, event);
          } else {
            showMessage(context, 'Kaydedildi');
          }
        } catch (e) {
          if (context.mounted) showMessage(context, '$e', error: true);
        }
      },
    );
  }
}

/// Fiyat etiketi: ücretsizse yeşil, fiyat varsa koyu, bilinmiyorsa gri.
class PriceTag extends StatelessWidget {
  const PriceTag({super.key, required this.event});
  final MapEvent event;

  @override
  Widget build(BuildContext context) {
    final unknown =
        event.priceStatus == PriceStatus.unknown ||
        (event.priceMin == null && event.priceMax == null);
    final (icon, color) = event.isFree
        ? (Icons.local_activity_rounded, AppColors.success)
        : unknown
        ? (Icons.help_outline_rounded, AppColors.inkSoft)
        : (Icons.local_activity_outlined, AppColors.ink);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: event.isFree ? 0.14 : 0.07),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 5),
          Text(
            EventFormat.price(event),
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: color, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    );
  }
}

/// "Tahmini" ya da "Bilet sayfasından" rozeti.
class PriceBadge extends StatelessWidget {
  const PriceBadge({super.key, required this.label, required this.status});
  final String label;
  final PriceStatus status;

  @override
  Widget build(BuildContext context) => _Pill(
    label: label,
    color: status == PriceStatus.estimated ? AppColors.amber : AppColors.sky,
    tooltip: status == PriceStatus.estimated
        ? 'Kaynakta fiyat yoktu; benzer etkinliklerden tahmin edildi.'
        : 'Fiyat bilet sayfasında bulundu.',
  );
}

/// "Başvuru ile" etiketi: bilet yerine başvuru formu / ön kayıt.
class RegistrationBadge extends StatelessWidget {
  const RegistrationBadge({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => _Pill(
    label: label,
    color: AppColors.teal,
    tooltip: 'Katılım bilet yerine başvuru formu ya da ön kayıtla.',
  );
}

/// Kullanıcının kendi paylaşımı: admin onayına kadar yalnızca ona görünür.
class PendingBadge extends StatelessWidget {
  const PendingBadge({super.key});

  @override
  Widget build(BuildContext context) => const _Pill(
    label: 'Onay bekliyor',
    color: AppColors.amber,
    tooltip: 'Paylaşımın admin onayından sonra herkese açılacak.',
  );
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.color,
    required this.tooltip,
  });
  final String label;
  final Color color;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.5)),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: AppColors.ink, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
