import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/catalog.dart';
import '../../../core/config/env.dart';
import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/domain/app_user.dart';
import '../../auth/presentation/widgets/auth_widgets.dart';
import '../../events/application/events_providers.dart';
import '../../events/domain/event_format.dart';
import '../../map/presentation/map_screen.dart' show izmirCenter;
import '../../share/application/share_providers.dart';
import '../../share/data/share_repository.dart';
import '../../share/domain/share_models.dart';
import '../application/organizer_providers.dart';
import '../data/organizer_repository.dart';
import '../domain/organizer_event.dart';

/// Organizatörün etkinlik gönderme formu. Gönderilen etkinlik admin onayına
/// kadar yalnızca organizatöre görünür. Saatler İzmir saatiyle girilir.
///
/// [share] verilirse form Instagram paylaşımının onay formudur: taslakla dolu
/// açılır, her kullanıcı gönderebilir ve etkinlik `submit_shared_event` ile
/// yazılır. Paylaşan pinini hemen görür; herkes admin onayından sonra.
class SubmitEventScreen extends ConsumerStatefulWidget {
  const SubmitEventScreen({
    super.key,
    this.showTiles = true,
    this.now,
    this.share,
  });

  /// Paylaşım modu: kaynak bağlantısı ve Claude'un çıkardığı taslak.
  final ShareContext? share;

  /// Testlerde ağ isteği atmamak için kapatılır.
  final bool showTiles;

  /// Testlerde sabit "şimdi".
  final DateTime? now;

  @override
  ConsumerState<SubmitEventScreen> createState() => _SubmitEventScreenState();
}

enum _VenueMode { existing, create }

class _SubmitEventScreenState extends ConsumerState<SubmitEventScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _venueQuery = TextEditingController();
  final _venueName = TextEditingController();
  final _venueAddress = TextEditingController();
  final _priceMin = TextEditingController();
  final _priceMax = TextEditingController();
  final _ticketUrl = TextEditingController();

  String? _category;
  late DateTime _day; // İzmir takvim günü (yalnızca y/m/d)
  TimeOfDay _start = const TimeOfDay(hour: 20, minute: 0);
  TimeOfDay? _end;
  _VenueMode _venueMode = _VenueMode.existing;
  VenueOption? _venue;
  List<VenueOption> _venueResults = const [];
  LatLng? _pin;
  bool _free = false;
  bool _registration = false;
  bool _submitting = false;
  Timer? _debounce;

  DateTime get _now => widget.now ?? DateTime.now();
  bool get _sharing => widget.share != null;
  EventPrefill? get _prefill => widget.share?.prefill;

  @override
  void initState() {
    super.initState();
    final local = EventFormat.toIstanbul(_now).add(const Duration(days: 1));
    _day = DateTime(local.year, local.month, local.day);
    final p = _prefill;
    if (p != null) _applyPrefill(p);
  }

  /// Taslağı forma yazar. Geçmişte kalan tarih alınmaz (form "gelecekte olmalı"
  /// der); bilinmeyen alanlar varsayılanında kalır.
  void _applyPrefill(EventPrefill p) {
    _title.text = p.title ?? '';
    _description.text = p.description ?? '';
    if (Catalog.categories.any((c) => c.id == p.category)) {
      _category = p.category;
    }
    final start = p.startsAt;
    if (start != null && start.isAfter(_now)) {
      final s = EventFormat.toIstanbul(start);
      _day = DateTime(s.year, s.month, s.day);
      _start = TimeOfDay(hour: s.hour, minute: s.minute);
      if (p.endsAt case final end? when end.isAfter(start)) {
        final e = EventFormat.toIstanbul(end);
        _end = TimeOfDay(hour: e.hour, minute: e.minute);
      }
    }
    if (p.knownVenue case final v?) {
      _venueMode = _VenueMode.existing;
      _venue = v;
    } else if (p.venueName != null && p.lat != null && p.lng != null) {
      _venueMode = _VenueMode.create;
      _venueName.text = p.venueName!;
      _venueAddress.text = p.venueAddress ?? '';
      _pin = LatLng(p.lat!, p.lng!);
    } else if (p.venueName case final name?) {
      _venueQuery.text = name;
      _venueName.text = name;
      _venueAddress.text = p.venueAddress ?? '';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchVenues(name);
      });
    }
    _free = p.isFree;
    if (!p.isFree) {
      if (p.priceMin case final v?) _priceMin.text = _formatPrice(v);
      if (p.priceMax case final v? when v != p.priceMin) {
        _priceMax.text = _formatPrice(v);
      }
    }
    _ticketUrl.text = p.ticketUrl ?? '';
    _registration = p.requiresRegistration;
  }

  static String _formatPrice(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void dispose() {
    for (final c in [
      _title,
      _description,
      _venueQuery,
      _venueName,
      _venueAddress,
      _priceMin,
      _priceMax,
      _ticketUrl,
    ]) {
      c.dispose();
    }
    _debounce?.cancel();
    super.dispose();
  }

  /// İzmir duvar saatini UTC ana çevirir.
  DateTime _instant(DateTime day, TimeOfDay t) => DateTime.utc(
    day.year,
    day.month,
    day.day,
    t.hour,
    t.minute,
  ).subtract(EventFormat.istanbulOffset);

  DateTime get _startsAt => _instant(_day, _start);

  /// Bitiş saati başlangıçtan önceyse ertesi güne sarkar (gece etkinlikleri).
  DateTime? get _endsAt {
    final end = _end;
    if (end == null) return null;
    final sameDay = _instant(_day, end);
    return sameDay.isAfter(_startsAt)
        ? sameDay
        : sameDay.add(const Duration(days: 1));
  }

  void _searchVenues(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final results = await ref
            .read(organizerRepositoryProvider)
            .searchVenues(q);
        if (mounted) setState(() => _venueResults = results);
      } on OrganizerFailure {
        if (mounted) setState(() => _venueResults = const []);
      }
    });
  }

  static double? _price(String s) =>
      double.tryParse(s.trim().replaceAll('.', '').replaceAll(',', '.'));

  String? _validate() {
    if (_category == null) return 'Bir kategori seç.';
    if (!_startsAt.isAfter(_now)) return 'Başlangıç saati gelecekte olmalı.';
    if (_venueMode == _VenueMode.existing && _venue == null) {
      return 'Kayıtlı bir mekân seç ya da yeni mekân ekle.';
    }
    if (_venueMode == _VenueMode.create) {
      if (_venueName.text.trim().isEmpty) return 'Mekân adını yaz.';
      if (_pin == null) return 'Mekânın yerini haritada işaretle.';
    }
    if (!_free) {
      final min = _price(_priceMin.text);
      final max = _price(_priceMax.text);
      if (min != null && max != null && min > max) {
        return 'En düşük fiyat en yüksekten büyük olamaz.';
      }
    }
    return null;
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final problem = _validate();
    if (problem != null) {
      showMessage(context, problem, error: true);
      return;
    }
    final creating = _venueMode == _VenueMode.create;
    final draft = EventDraft(
      title: _title.text.trim(),
      category: _category!,
      startsAt: _startsAt,
      endsAt: _endsAt,
      description: _description.text.trim().ifEmptyNull,
      venueId: creating ? null : _venue!.id,
      venueName: creating ? _venueName.text.trim() : null,
      venueAddress: creating ? _venueAddress.text.trim().ifEmptyNull : null,
      lat: creating ? _pin!.latitude : null,
      lng: creating ? _pin!.longitude : null,
      isFree: _free,
      priceMin: _free ? null : _price(_priceMin.text),
      priceMax: _free ? null : _price(_priceMax.text),
      ticketUrl: _ticketUrl.text.trim().ifEmptyNull,
      requiresRegistration: _registration,
    );
    setState(() => _submitting = true);
    try {
      if (_sharing) {
        await ref
            .read(shareRepositoryProvider)
            .submit(draft, sourceUrl: widget.share!.sourceUrl);
        if (!mounted) return;
        // Bekleyen paylaşım events_near'da paylaşana döner: harita tazelenir.
        ref.invalidate(upcomingEventsProvider);
        ref.invalidate(mapEventsProvider);
        showMessage(
          context,
          'Pin haritanda. Admin onayından sonra herkese açılacak.',
        );
        context.go(Routes.map);
        return;
      }
      await ref.read(organizerRepositoryProvider).submit(draft);
      if (!mounted) return;
      refreshOrganizer(ref);
      showMessage(context, 'Etkinliğin onaya gönderildi');
      context.canPop() ? context.pop() : context.go(Routes.home);
    } on OrganizerFailure catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } on ShareFailure catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _pickDay() async {
    final today = EventFormat.toIstanbul(_now);
    final first = DateTime(today.year, today.month, today.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _day.isBefore(first) ? first : _day,
      firstDate: first,
      lastDate: first.add(const Duration(days: 365)),
    );
    if (picked != null) setState(() => _day = picked);
  }

  Future<void> _pickTime({required bool end}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: end
          ? (_end ?? _start.replacing(hour: (_start.hour + 2) % 24))
          : _start,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() => end ? _end = picked : _start = picked);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final role = _sharing ? UserRole.user : UserRole.organizer;
    final accent = AppColors.accentFor(role);
    String hm(TimeOfDay t) =>
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Geri',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.home),
        ),
        title: Text(trUpper(_sharing ? 'Paylaşımı onayla' : 'Etkinlik gönder')),
      ),
      body: AuroraBackground(
        colors: AppColors.blobsFor(role),
        intensity: 0.6,
        child: SafeArea(
          child: Material(
            type: MaterialType.transparency,
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  MaxWidth(
                    width: 560,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _sharing
                              ? 'Bilgileri gönderiden okuduk; kontrol edip '
                                    'düzelt. Gönderince pin hemen senin '
                                    'haritanda görünür, herkese admin '
                                    'onayından sonra açılır.'
                              : 'Etkinliğin admin onayından sonra haritada yayınlanır.',
                          style: text.bodyMedium?.copyWith(
                            color: AppColors.inkSoft,
                          ),
                        ),
                        if (_sharing) ..._shareNotes(text),
                        const SizedBox(height: 20),
                        const SectionLabel('Etkinlik'),
                        TextFormField(
                          key: const ValueKey('event-title'),
                          controller: _title,
                          maxLength: 120,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Etkinlik adı',
                            counterText: '',
                          ),
                          validator: (v) => (v?.trim().isEmpty ?? true)
                              ? 'Etkinlik adı gerekli'
                              : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _description,
                          maxLines: 4,
                          minLines: 2,
                          maxLength: 1000,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Açıklama (isteğe bağlı)',
                            alignLabelWithHint: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text('Kategori', style: text.titleSmall),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final c in Catalog.categories)
                              CategoryChip(
                                category: c,
                                selected: _category == c.id,
                                onTap: () => setState(() => _category = c.id),
                              ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const SectionLabel('Tarih ve saat (İzmir)'),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _PickerChip(
                              icon: Icons.calendar_today_rounded,
                              label: DateFormat(
                                'd MMMM y EEEE',
                                'tr',
                              ).format(_day),
                              onTap: _pickDay,
                            ),
                            _PickerChip(
                              icon: Icons.schedule_rounded,
                              label: 'Başlangıç ${hm(_start)}',
                              onTap: () => _pickTime(end: false),
                            ),
                            _PickerChip(
                              icon: Icons.timelapse_rounded,
                              label: _end == null
                                  ? 'Bitiş ekle'
                                  : 'Bitiş ${hm(_end!)}',
                              onTap: () => _pickTime(end: true),
                              onClear: _end == null
                                  ? null
                                  : () => setState(() => _end = null),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        const SectionLabel('Mekân'),
                        PillSelector<_VenueMode>(
                          options: _VenueMode.values,
                          value: _venueMode,
                          accent: accent,
                          labelOf: (m) => switch (m) {
                            _VenueMode.existing => 'Kayıtlı mekân',
                            _VenueMode.create => 'Yeni mekân',
                          },
                          onChanged: (m) => setState(() => _venueMode = m),
                        ),
                        ?_cityNote(text),
                        const SizedBox(height: 12),
                        if (_venueMode == _VenueMode.existing)
                          ..._existingVenue(text)
                        else
                          ..._newVenue(text),
                        const SizedBox(height: 24),
                        const SectionLabel('Fiyat ve katılım'),
                        GlassCard(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          // ListTile mürekkebi GlassCard'ın arka planında kaybolmasın.
                          child: Material(
                            type: MaterialType.transparency,
                            child: Column(
                              children: [
                                SwitchListTile(
                                  title: const Text('Ücretsiz'),
                                  value: _free,
                                  onChanged: (v) => setState(() => _free = v),
                                ),
                                SwitchListTile(
                                  title: const Text('Başvuru / ön kayıt ile'),
                                  subtitle: const Text(
                                    'Bilet yerine form ya da kontenjanla katılım',
                                  ),
                                  value: _registration,
                                  onChanged: (v) =>
                                      setState(() => _registration = v),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!_free) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _priceField(_priceMin, 'En düşük ₺'),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _priceField(_priceMax, 'En yüksek ₺'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Fiyatı bilmiyorsan boş bırak.',
                            style: text.bodySmall?.copyWith(
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _ticketUrl,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText:
                                'Bilet / başvuru bağlantısı (isteğe bağlı)',
                            prefixIcon: Icon(Icons.link_rounded),
                          ),
                          validator: (v) {
                            final s = v?.trim() ?? '';
                            if (s.isEmpty) return null;
                            final uri = Uri.tryParse(s);
                            return uri != null &&
                                    (uri.scheme == 'https' ||
                                        uri.scheme == 'http') &&
                                    uri.host.isNotEmpty
                                ? null
                                : 'https:// ile başlayan bir bağlantı gir';
                          },
                        ),
                        const SizedBox(height: 28),
                        PrimaryButton(
                          label: _sharing ? 'Haritaya ekle' : 'Onaya gönder',
                          icon: _sharing
                              ? Icons.add_location_alt_rounded
                              : Icons.send_rounded,
                          busy: _submitting,
                          onPressed: _submit,
                        ),
                      ],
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

  /// Paylaşım modunda kaynak bağlantısı ve kontrol edilmesi gereken alanlar.
  List<Widget> _shareNotes(TextTheme text) {
    final p = _prefill;
    final notes = <String>[
      if (p == null) 'Gönderiden bilgi okunamadı; alanları sen doldur.',
      if (p != null && (p.startsAt == null || !p.startsAt!.isAfter(_now)))
        'Gönderide gelecek bir tarih ve saat bulamadık; kontrol et.',
      if (p != null && p.venueMatch == VenueMatch.geocoded)
        'Mekânın konumunu tahmin ettik; haritadaki işareti kontrol et.',
      if (p != null && p.venueMatch == VenueMatch.none && p.venueName != null)
        'Mekânı bulamadık; listeden seç ya da haritada işaretle.',
    ];
    final source = widget.share?.sourceUrl;
    return [
      if (source != null) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            const Icon(Icons.link_rounded, size: 16, color: AppColors.inkSoft),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
              ),
            ),
          ],
        ),
      ],
      for (final n in notes) ...[const SizedBox(height: 8), _noteRow(text, n)],
    ];
  }

  /// Mekân bölümünde, gönderide şehrin nasıl geçtiğine göre uyarı.
  Widget? _cityNote(TextTheme text) {
    final note = switch (_prefill?.city) {
      ShareCity.unstated =>
        'Gönderide İzmir yazmıyor. Bu etkinlik İzmir\'de mi, emin misin?',
      ShareCity.elsewhere =>
        'Gönderide başka bir şehir yazıyor; bu etkinlik İzmir\'de yer almıyor. '
            'Harita yalnızca İzmir içindir.',
      _ => null,
    };
    if (note == null) return null;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: _noteRow(
        text,
        note,
        color: _prefill!.city == ShareCity.elsewhere
            ? AppColors.error
            : AppColors.amber,
      ),
    );
  }

  Widget _noteRow(
    TextTheme text,
    String note, {
    Color color = AppColors.amber,
  }) => Row(
    key: ValueKey('share-note-$note'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(Icons.info_outline_rounded, size: 18, color: color),
      const SizedBox(width: 6),
      Expanded(child: Text(note, style: text.bodySmall)),
    ],
  );

  Widget _priceField(TextEditingController c, String label) => TextFormField(
    controller: c,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
    decoration: InputDecoration(labelText: label),
  );

  List<Widget> _existingVenue(TextTheme text) {
    final selected = _venue;
    if (selected != null) {
      return [
        GlassCard(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Material(
            type: MaterialType.transparency,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.place_rounded, color: AppColors.coral),
              title: Text(selected.name),
              subtitle: selected.address == null
                  ? null
                  : Text(selected.address!),
              trailing: IconButton(
                tooltip: 'Mekânı değiştir',
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _venue = null),
              ),
            ),
          ),
        ),
      ];
    }
    return [
      TextField(
        key: const ValueKey('venue-search'),
        controller: _venueQuery,
        onChanged: _searchVenues,
        decoration: const InputDecoration(
          labelText: 'Mekân ara',
          prefixIcon: Icon(Icons.search_rounded),
        ),
      ),
      for (final v in _venueResults)
        ListTile(
          leading: const Icon(Icons.place_outlined),
          title: Text(v.name),
          subtitle: v.address == null ? null : Text(v.address!),
          onTap: () => setState(() {
            _venue = v;
            _venueResults = const [];
          }),
        ),
      if (_venueQuery.text.trim().length >= 2 && _venueResults.isEmpty)
        TextButton.icon(
          icon: const Icon(Icons.add_location_alt_outlined),
          label: const Text('Bulamadın mı? Yeni mekân ekle'),
          onPressed: () => setState(() {
            _venueMode = _VenueMode.create;
            _venueName.text = _venueQuery.text.trim();
          }),
        ),
    ];
  }

  List<Widget> _newVenue(TextTheme text) => [
    TextField(
      key: const ValueKey('venue-name'),
      controller: _venueName,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(labelText: 'Mekân adı'),
    ),
    const SizedBox(height: 12),
    TextField(
      controller: _venueAddress,
      decoration: const InputDecoration(labelText: 'Adres (isteğe bağlı)'),
    ),
    const SizedBox(height: 12),
    Text(
      _pin == null
          ? 'Haritada mekânın yerine dokun.'
          : 'Konum işaretlendi. Değiştirmek için başka bir yere dokun.',
      style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
    ),
    const SizedBox(height: 8),
    ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: SizedBox(
        height: 240,
        child: FlutterMap(
          key: const ValueKey('venue-map'),
          options: MapOptions(
            initialCenter: _pin ?? izmirCenter,
            initialZoom: 12,
            minZoom: 8,
            maxZoom: 18,
            backgroundColor: const Color(0xFFF4EEEA),
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onTap: (_, point) => setState(() => _pin = point),
          ),
          children: [
            if (widget.showTiles)
              TileLayer(
                urlTemplate: Env.hasMapbox
                    ? 'https://api.mapbox.com/styles/v1/mapbox/streets-v12/tiles/256/{z}/{x}/{y}@2x?access_token={accessToken}'
                    : 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                additionalOptions: Env.hasMapbox
                    ? const {'accessToken': Env.mapboxPublicToken}
                    : const {},
                userAgentPackageName: 'com.eventmap.event_map',
              ),
            if (_pin != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _pin!,
                    width: 40,
                    height: 40,
                    alignment: Alignment.topCenter,
                    child: const Icon(
                      Icons.location_on_rounded,
                      size: 40,
                      color: AppColors.coral,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  ];
}

class _PickerChip extends StatelessWidget {
  const _PickerChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onClear,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    return InputChip(
      avatar: Icon(icon, size: 18),
      label: Text(label),
      onPressed: onTap,
      onDeleted: onClear,
      deleteButtonTooltipMessage: 'Kaldır',
    );
  }
}

extension on String {
  String? get ifEmptyNull => isEmpty ? null : this;
}
