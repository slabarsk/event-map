import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/common.dart';
import '../../auth/presentation/widgets/auth_widgets.dart';
import '../../events/application/events_providers.dart';
import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';
import '../application/reminders_provider.dart';
import '../domain/reminder_timing.dart';

/// Kayıtlı etkinlik için hatırlatıcı. Kaydettikten hemen sonra önce
/// "hatırlatalım mı?" diye sorar; evet denirse etkinlikten 2 saat önceyi
/// önerir, gün ve saat değiştirilebilir.
class ReminderSheet extends ConsumerStatefulWidget {
  const ReminderSheet({super.key, required this.event, required this.askFirst});
  final MapEvent event;
  final bool askFirst;

  /// Kaydet'e basıldıktan sonra.
  static Future<void> offer(BuildContext context, MapEvent event) =>
      _show(context, event, askFirst: true);

  /// Kayıtlı etkinlikler listesinden: doğrudan zaman seçimi.
  static Future<void> edit(BuildContext context, MapEvent event) =>
      _show(context, event, askFirst: false);

  static Future<void> _show(
    BuildContext context,
    MapEvent event, {
    required bool askFirst,
  }) async {
    final message = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ReminderSheet(event: event, askFirst: askFirst),
    );
    if (message != null && context.mounted) showMessage(context, message);
  }

  @override
  ConsumerState<ReminderSheet> createState() => _ReminderSheetState();
}

class _ReminderSheetState extends ConsumerState<ReminderSheet> {
  late bool _asking = widget.askFirst;
  late final DateTime? _existing = ref
      .read(remindersProvider)
      .value?[widget.event.id];
  late DateTime _day;
  late int _hour;
  late int _minute;
  bool _saving = false;
  String? _failure;

  DateTime get _now => ref.read(clockProvider)();
  DateTime get _at => ReminderTiming.combine(_day, _hour, _minute);

  @override
  void initState() {
    super.initState();
    final at = _existing ?? ReminderTiming.suggest(widget.event, _now);
    _day = EventFormat.istanbulDayStart(at);
    final local = EventFormat.toIstanbul(at);
    _hour = local.hour;
    _minute = local.minute;
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _failure = null;
    });
    try {
      final ok = await ref
          .read(remindersProvider.notifier)
          .set(widget.event, _at);
      if (!mounted) return;
      if (!ok) {
        setState(
          () => _failure =
              'Bildirim izni verilmedi. Telefonunun ayarlarından izin verip '
              'tekrar deneyebilirsin.',
        );
        return;
      }
      Navigator.pop(
        context,
        'Hatırlatıcı kuruldu · ${EventFormat.when(_at, now: _now)}',
      );
    } on Exception {
      if (mounted) setState(() => _failure = 'Hatırlatıcı kurulamadı.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove() async {
    await ref.read(remindersProvider.notifier).remove(widget.event.id);
    if (mounted) Navigator.pop(context, 'Hatırlatıcı kaldırıldı');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topCenter,
        child: _asking ? _offer(context) : _picker(context),
      ),
    ),
  );

  Widget _offer(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      key: const ValueKey('reminder-offer'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _BellBadge(icon: Icons.bookmark_added_rounded),
        const SizedBox(height: 14),
        Text('Kaydedildi', style: text.titleLarge, textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(
          'Sana etkinlikten önce hatırlatalım mı?',
          style: text.bodyMedium?.copyWith(color: AppColors.inkSoft),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        _EventSummary(event: widget.event, now: _now),
        const SizedBox(height: 20),
        PrimaryButton(
          icon: Icons.notifications_active_outlined,
          label: 'Evet, hatırlat',
          onPressed: () => setState(() => _asking = false),
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Hayır, teşekkürler'),
        ),
      ],
    );
  }

  Widget _picker(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final now = _now;
    final at = _at;
    final error = _failure ?? ReminderTiming.validate(at, widget.event, now);
    final today = EventFormat.istanbulDayStart(now);
    final eventDay = EventFormat.istanbulDayStart(widget.event.startsAt);
    String dayLabel(DateTime day) {
      final name = switch (day.difference(today).inDays) {
        0 => 'Bugün',
        1 => 'Yarın',
        _ => DateFormat('EEE d MMM', 'tr').format(EventFormat.toIstanbul(day)),
      };
      return day == eventDay ? '$name · Etkinlik' : name;
    }

    // Etkinlik bugünse seçilecek tek gün var; gün bölümü gösterilmez.
    final days = ReminderTiming.days(widget.event, now);
    final pickDay = days.length > 1;

    return Column(
      key: const ValueKey('reminder-picker'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Hatırlatıcı', style: text.titleLarge),
        const SizedBox(height: 4),
        Text(
          _existing != null
              ? 'Hatırlatma zamanını değiştirebilir ya da kaldırabilirsin.'
              : pickDay
              ? 'Önerimiz etkinlikten 2 saat önce. İstersen günü ve saati değiştir.'
              : 'Önerimiz etkinlikten 2 saat önce. İstersen saati değiştir.',
          style: text.bodyMedium?.copyWith(color: AppColors.inkSoft),
        ),
        const SizedBox(height: 18),
        if (pickDay) ...[
          const SectionLabel('Gün'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final day in days)
                ChoiceChip(
                  label: Text(dayLabel(day)),
                  selected: day == _day,
                  onSelected: (_) => setState(() {
                    _day = day;
                    _failure = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 18),
        ],
        const SectionLabel('Saat'),
        SizedBox(
          height: 140,
          child: CupertinoDatePicker(
            key: const ValueKey('reminder-time'),
            mode: CupertinoDatePickerMode.time,
            use24hFormat: true,
            minuteInterval: ReminderTiming.minuteStep,
            initialDateTime: DateTime(2000, 1, 1, _hour, _minute),
            onDateTimeChanged: (t) => setState(() {
              _hour = t.hour;
              _minute = t.minute;
              _failure = null;
            }),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: error == null
                ? AppColors.coralSoft
                : AppColors.error.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Icon(
                error == null ? Icons.alarm_rounded : Icons.error_outline,
                color: error == null ? AppColors.coral : AppColors.error,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      DateFormat(
                        'd MMMM EEEE, HH:mm',
                        'tr',
                      ).format(EventFormat.toIstanbul(at)),
                      key: const ValueKey('reminder-at'),
                      style: text.titleSmall,
                    ),
                    Text(
                      error ?? ReminderTiming.leadLabel(at, widget.event),
                      key: const ValueKey('reminder-note'),
                      style: text.bodySmall?.copyWith(
                        color: error == null
                            ? AppColors.inkSoft
                            : AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        PrimaryButton(
          key: const ValueKey('reminder-save'),
          icon: Icons.alarm_add_rounded,
          label: _existing == null ? 'Hatırlatıcıyı kur' : 'Güncelle',
          busy: _saving,
          onPressed:
              ReminderTiming.validate(at, widget.event, now) == null && !_saving
              ? _save
              : null,
        ),
        const SizedBox(height: 4),
        if (_existing != null)
          TextButton(
            onPressed: _saving ? null : _remove,
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Hatırlatıcıyı kaldır'),
          )
        else
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Vazgeç'),
          ),
      ],
    );
  }
}

class _BellBadge extends StatelessWidget {
  const _BellBadge({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 64,
      height: 64,
      decoration: const BoxDecoration(
        color: AppColors.coralSoft,
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: AppColors.coral, size: 30),
    ),
  );
}

class _EventSummary extends StatelessWidget {
  const _EventSummary({required this.event, required this.now});
  final MapEvent event;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            event.title,
            style: text.titleSmall,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            '${EventFormat.when(event.startsAt, now: now)} · ${event.venueName}',
            style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }
}

/// Kayıtlı etkinlik kartının alt satırında: kurulu hatırlatıcının zamanı ya
/// da "Hatırlat". Dokununca hatırlatıcı açılır.
class ReminderChip extends ConsumerWidget {
  const ReminderChip({super.key, required this.event, required this.now});
  final MapEvent event;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final at = ref.watch(remindersProvider).value?[event.id];
    if (at == null && !ReminderTiming.canRemind(event, now)) {
      return const SizedBox.shrink();
    }
    final set = at != null;
    final label = set ? EventFormat.when(at, now: now) : 'Hatırlat';
    return Semantics(
      button: true,
      label: set ? 'Hatırlatıcı: $label. Değiştir' : 'Hatırlatıcı ekle',
      excludeSemantics: true,
      child: Material(
        key: ValueKey('reminder-chip-${event.id}'),
        color: set ? AppColors.coralSoft : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: AppColors.coral.withValues(alpha: set ? 0 : 0.5),
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => ReminderSheet.edit(context, event),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  set ? Icons.alarm_on_rounded : Icons.add_alarm_rounded,
                  size: 16,
                  color: AppColors.coral,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: AppColors.coralDeep,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
