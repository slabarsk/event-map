import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/catalog.dart';
import '../../../core/links.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/application/auth_controller.dart';
import '../../reminders/application/reminders_provider.dart';
import '../../reminders/domain/reminder_timing.dart';
import '../../reminders/presentation/reminder_sheet.dart';
import '../../saved/application/saved_providers.dart';
import '../application/events_providers.dart';
import '../data/event_actions.dart';
import '../domain/event.dart';
import '../domain/event_detail.dart';
import '../domain/event_format.dart';
import '../domain/event_share.dart';
import 'event_visuals.dart';
import 'venue_events_sheet.dart';

/// Tek etkinliğin sayfası: görsel, tarih, mekân, fiyat, açıklama, bilet ve
/// kaynak bağlantıları. Veri `event_detail` RPC'siyle kimliğinden okunur; bu
/// yüzden adres (`/event/<id>`) doğrudan da açılabilir. Paylaşılan bağlantıyla
/// gelen, oturumu olmayan biri de sayfayı görür; kaydetme ve hatırlatıcı
/// yerine katılma çağrısı çıkar.
class EventDetailScreen extends ConsumerWidget {
  const EventDetailScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(eventDetailProvider(id));
    final signedIn = ref.watch(authControllerProvider).value != null;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Geri',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.home),
        ),
        title: Text(trUpper('Etkinlik')),
        actions: [
          if (detail.value case final d? when signedIn)
            SaveEventButton(event: d.event),
        ],
      ),
      body: AuroraBackground(
        intensity: 0.6,
        child: SafeArea(
          child: switch (detail) {
            AsyncData(:final value) when value != null => _Body(
              detail: value,
              signedIn: signedIn,
            ),
            AsyncData() => _Message(
              key: const ValueKey('event-detail-missing'),
              icon: Icons.event_busy_rounded,
              title: 'Etkinlik bulunamadı',
              body: 'Kaldırılmış ya da artık yayında olmayabilir.',
              action: 'Haritayı aç',
              onAction: () => context.go(Routes.map),
            ),
            AsyncError(:final error) => _Message(
              key: const ValueKey('event-detail-error'),
              icon: Icons.error_outline_rounded,
              title: '$error',
              action: 'Tekrar dene',
              onAction: () => ref.invalidate(eventDetailProvider(id)),
            ),
            _ => const Center(child: CircularProgressIndicator()),
          },
        ),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.detail, required this.signedIn});
  final EventDetail detail;
  final bool signedIn;

  MapEvent get event => detail.event;

  Future<void> _open(BuildContext context, WidgetRef ref, Uri? uri) async {
    if (uri == null) return;
    var opened = false;
    try {
      opened = await ref.read(urlOpenerProvider)(uri);
    } catch (_) {
      opened = false;
    }
    if (!opened && context.mounted) {
      showMessage(context, 'Bağlantı açılamadı.', error: true);
    }
  }

  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final actions = ref.read(eventActionsProvider);
    final shared = await actions.share(
      EventShare.text(event),
      subject: event.title,
    );
    if (shared || !context.mounted) return;
    // Paylaşım sayfası olmayan tarayıcı: bağlantı panoya; pano da kapalıysa
    // elle kopyalanması için gösterilir.
    final link = EventShare.link(event.id).toString();
    final copied = await actions.copy(link);
    if (!context.mounted) return;
    if (copied) {
      showMessage(context, 'Bağlantı kopyalandı');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Etkinlik bağlantısı'),
        content: SelectableText(link, key: const ValueKey('event-share-link')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final now = ref.read(clockProvider)();
    final cat = eventCategoryOf(event.category);
    final ticket = webUri(event.ticketUrl);
    final priceSource = webUri(event.priceSourceUrl);
    final badge = EventFormat.priceBadge(event);
    final registration = EventFormat.registrationBadge(event);
    final saved =
        signedIn &&
        (ref.watch(savedIdsProvider).value?.contains(event.id) ?? false);
    final reminderSet =
        signedIn && ref.watch(remindersProvider).value?[event.id] != null;
    final sources = [
      for (final s in detail.sources)
        if (webUri(s.url) != null) s,
    ];

    return ListView(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        32 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        MaxWidth(
          width: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Hero(event: event, category: cat),
              const SizedBox(height: 18),
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 5, 12, 5),
                  decoration: BoxDecoration(
                    color: cat.color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(cat.icon, size: 16, color: cat.color),
                      const SizedBox(width: 6),
                      Text(
                        cat.label,
                        style: text.labelLarge?.copyWith(
                          color: AppColors.ink,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                event.title,
                key: const ValueKey('event-detail-title'),
                style: AppTheme.display(26),
              ),
              const SizedBox(height: 16),
              GlassCard(
                padding: const EdgeInsets.all(16),
                radius: 24,
                opacity: 0.85,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _InfoRow(
                      icon: Icons.event_rounded,
                      title: EventFormat.fullDate(
                        event.startsAt,
                        endsAt: event.endsAt,
                      ),
                      subtitle: EventFormat.relativeDay(
                        event.startsAt,
                        now: now,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _InfoRow(
                      key: const ValueKey('event-detail-venue'),
                      icon: Icons.place_outlined,
                      title: event.venueName,
                      subtitle: event.venueAddress,
                      trailing: Icons.directions_outlined,
                      onTap: () => _open(
                        context,
                        ref,
                        directionsUri(event.lat, event.lng),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (EventFormat.showsPrice(event))
                          PriceTag(event: event),
                        if (badge != null)
                          PriceBadge(label: badge, status: event.priceStatus),
                        if (registration != null)
                          RegistrationBadge(label: registration),
                      ],
                    ),
                    if (priceSource != null) ...[
                      const SizedBox(height: 4),
                      TextButton.icon(
                        key: const ValueKey('event-detail-price-source'),
                        onPressed: () => _open(context, ref, priceSource),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Fiyatın bulunduğu sayfa'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (ticket != null)
                FilledButton.icon(
                  key: const ValueKey('event-detail-ticket'),
                  onPressed: () => _open(context, ref, ticket),
                  icon: Icon(
                    event.requiresRegistration
                        ? Icons.how_to_reg_rounded
                        : Icons.confirmation_number_outlined,
                  ),
                  label: Text(
                    event.requiresRegistration
                        ? 'Başvuru sayfasını aç'
                        : 'Bilet sayfasını aç',
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('event-detail-calendar'),
                      onPressed: () => CalendarSheet.show(context, event),
                      icon: const Icon(Icons.event_available_rounded),
                      label: const Text('Takvime ekle'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('event-detail-share'),
                      onPressed: () => _share(context, ref),
                      icon: const Icon(Icons.ios_share_rounded),
                      label: const Text('Paylaş'),
                    ),
                  ),
                ],
              ),
              if (saved &&
                  (reminderSet || ReminderTiming.canRemind(event, now))) ...[
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: ReminderChip(event: event, now: now),
                ),
              ],
              if (event.description case final d? when d.trim().isNotEmpty) ...[
                const SizedBox(height: 22),
                const SectionLabel('Hakkında'),
                Text(
                  d.trim(),
                  key: const ValueKey('event-detail-description'),
                  style: text.bodyLarge,
                ),
              ],
              if (sources.isNotEmpty) ...[
                const SizedBox(height: 22),
                const SectionLabel('Kaynaklar'),
                for (final s in sources)
                  _SourceRow(
                    source: s,
                    onTap: () => _open(context, ref, webUri(s.url)),
                  ),
              ],
              if (!signedIn) ...[
                const SizedBox(height: 22),
                GlassCard(
                  key: const ValueKey('event-detail-join'),
                  padding: const EdgeInsets.all(18),
                  radius: 24,
                  opacity: 0.85,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        "İzmir'de bu akşam başka neler var?",
                        style: text.titleMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "Event Map İzmir'deki etkinlikleri birçok kaynaktan "
                        'tek haritada toplar. Kaydetmek ve hatırlatıcı kurmak '
                        'için katıl.',
                        style: text.bodyMedium,
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => context.go(Routes.welcome),
                        icon: const Icon(Icons.map_rounded),
                        label: const Text("Event Map'e katıl"),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero({required this.event, required this.category});
  final MapEvent event;
  final EventCategory category;

  @override
  Widget build(BuildContext context) {
    final url = webUri(event.imageUrl);
    final fallback = Container(
      color: category.color.withValues(alpha: 0.16),
      alignment: Alignment.center,
      child: Icon(category.icon, size: 56, color: category.color),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: AspectRatio(
        // Görseli olmayan etkinlikte yedek kapak basık tutulur; boş bir dev
        // kutu içeriği aşağı itmesin.
        aspectRatio: url == null ? 3 : 16 / 9,
        child: url == null
            ? KeyedSubtree(
                key: const ValueKey('event-detail-image-fallback'),
                child: fallback,
              )
            : Image.network(
                url.toString(),
                key: const ValueKey('event-detail-image'),
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : fallback,
                errorBuilder: (_, _, _) => KeyedSubtree(
                  key: const ValueKey('event-detail-image-fallback'),
                  child: fallback,
                ),
              ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final IconData? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 22, color: AppColors.coral),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleSmall),
              if (subtitle case final s? when s.isNotEmpty)
                Text(
                  s,
                  style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
                ),
            ],
          ),
        ),
        if (trailing != null) ...[
          const SizedBox(width: 8),
          Icon(trailing, size: 22, color: AppColors.inkSoft),
        ],
      ],
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      hint: 'Yol tarifini aç',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: row,
        ),
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({required this.source, required this.onTap});
  final EventSourceLink source;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final host = webUri(source.url)?.host ?? source.url;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassCard(
        padding: EdgeInsets.zero,
        radius: 18,
        opacity: 0.85,
        // Cam kartın dolgusu altında kalmasın diye dokunma efekti kendi
        // şeffaf Material'inde çizilir.
        child: Material(
          type: MaterialType.transparency,
          child: ListTile(
            onTap: onTap,
            title: Text(source.name, style: text.titleSmall),
            subtitle: Text(
              host,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
            ),
            trailing: const Icon(Icons.open_in_new_rounded, size: 20),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String? body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: MaxWidth(
          width: 560,
          child: GlassCard(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 40, color: AppColors.inkFaint),
                const SizedBox(height: 12),
                Text(
                  title,
                  style: text.titleMedium,
                  textAlign: TextAlign.center,
                ),
                if (body != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    body!,
                    style: text.bodyMedium,
                    textAlign: TextAlign.center,
                  ),
                ],
                if (action != null) ...[
                  const SizedBox(height: 14),
                  TextButton(onPressed: onAction, child: Text(action!)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Takvime ekle" seçenekleri. Telefonda takvim uygulamasının kendi ekranı
/// açılır; web'de Google Takvim ya da Apple Takvim / Outlook için `.ics`.
class CalendarSheet extends ConsumerWidget {
  const CalendarSheet({super.key, required this.event});
  final MapEvent event;

  static Future<void> show(BuildContext context, MapEvent event) =>
      showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => CalendarSheet(event: event),
      );

  Future<void> _run(
    BuildContext context,
    Future<bool> Function() action,
    String failure,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    var ok = false;
    try {
      ok = await action();
    } catch (_) {
      ok = false;
    }
    if (!ok) {
      messenger.showSnackBar(SnackBar(content: Text(failure)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.read(eventActionsProvider);
    final now = ref.read(clockProvider)();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Takvime ekle',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (actions.hasDeviceCalendar)
              ListTile(
                key: const ValueKey('calendar-device'),
                leading: const Icon(Icons.calendar_month_rounded),
                title: const Text('Cihazın takvimi'),
                subtitle: const Text('Takvim uygulamasında dolu açılır'),
                onTap: () => _run(
                  context,
                  () => actions.addToDeviceCalendar(event),
                  'Takvim uygulaması açılamadı.',
                ),
              ),
            ListTile(
              key: const ValueKey('calendar-google'),
              leading: const Icon(Icons.event_rounded),
              title: const Text('Google Takvim'),
              onTap: () => _run(
                context,
                () => ref.read(urlOpenerProvider)(
                  EventShare.googleCalendar(event),
                ),
                'Google Takvim açılamadı.',
              ),
            ),
            if (!actions.hasDeviceCalendar)
              ListTile(
                key: const ValueKey('calendar-ics'),
                leading: const Icon(Icons.download_rounded),
                title: const Text('Apple Takvim / Outlook'),
                subtitle: const Text('Takvim dosyası (.ics) indirilir'),
                onTap: () => _run(
                  context,
                  () => actions.saveIcs(
                    EventShare.ics(event, now: now),
                    fileName: EventShare.icsFileName(event),
                  ),
                  'Takvim dosyası hazırlanamadı.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
