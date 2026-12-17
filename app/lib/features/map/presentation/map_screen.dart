import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/common.dart';
import '../../events/application/events_providers.dart';
import '../../events/domain/event.dart';
import '../../events/presentation/event_visuals.dart';
import '../../search/application/search_providers.dart';
import '../application/map_filter_provider.dart';
import '../domain/map_filters.dart';
import 'widgets/event_map_view.dart';
import 'widgets/map_filter_sheet.dart';

export 'widgets/event_map_view.dart' show izmirCenter;

const _initialZoom = 12.0;

class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key, this.showTiles = true});
  final bool showTiles;

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  final _map = MapController();

  /// Son kamera ayarında görülen filtreler; yalnızca saat aralığı değiştiyse
  /// kamera yerinde kalır, çubuk sürüklenirken harita zıplamaz.
  MapFilters? _seenFilters;

  @override
  void dispose() {
    _map.dispose();
    super.dispose();
  }

  CameraFit? _fit(List<VenueGroup> groups, LatLng? location) {
    final size = MediaQuery.sizeOf(context);
    final points = [for (final g in groups) LatLng(g.lat, g.lng), ?location];
    if (points.isEmpty) return null;
    // Tek koordinat da sabit zoom ile kadraja alınır.
    if (points.every((p) => p == points.first)) {
      return CameraFit.bounds(
        bounds: LatLngBounds(
          LatLng(points.first.latitude - 0.004, points.first.longitude - 0.004),
          LatLng(points.first.latitude + 0.004, points.first.longitude + 0.004),
        ),
        maxZoom: 15,
      );
    }
    return CameraFit.coordinates(
      coordinates: points,
      padding: EdgeInsets.fromLTRB(
        48,
        (size.height * 0.35).clamp(0.0, 210.0),
        48,
        (size.height * 0.25).clamp(0.0, 180.0) +
            // Saat çubuğu açıkken pinler onun altında kalmasın.
            (ref.read(mapFiltersProvider).hourBounds == null ? 0 : 84),
      ),
      maxZoom: 15,
    );
  }

  void _resetCamera() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _map.move(izmirCenter, _initialZoom);
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = ref.watch(venueGroupsProvider);
    final search = ref.watch(mapSearchProvider);
    final filters = ref.watch(mapFiltersProvider);
    final values = groups.value ?? const <VenueGroup>[];
    final here = filters.location ?? search?.location;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final hourBar = filters.hourBounds != null;
    // Saat çubuğu açıkken sağdaki düğmeler onun üstüne çıkar.
    final controlsLift = hourBar ? 84.0 : 0.0;

    // Filtreler/aramanın değişmesi mevcut haritanın kamerasını da günceller.
    ref.listen(venueGroupsProvider, (_, next) {
      final current = ref.read(mapFiltersProvider);
      final seen = _seenFilters;
      _seenFilters = current;
      if (seen != null &&
          seen != current &&
          seen.withoutHours == current.withoutHours) {
        return;
      }
      if (current.activeCount == 0 && ref.read(mapSearchProvider) == null) {
        return;
      }
      final fit = _fit(
        next.value ?? const [],
        ref.read(mapFiltersProvider).location ??
            ref.read(mapSearchProvider)?.location,
      );
      if (fit != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _map.fitCamera(fit);
        });
      }
    });

    // Filtre ve arama tamamen kalkınca kamera önceki dar kadrajda kalmaz.
    ref.listen(mapFiltersProvider, (previous, next) {
      if ((previous?.activeCount ?? 0) > 0 &&
          next.activeCount == 0 &&
          ref.read(mapSearchProvider) == null) {
        _resetCamera();
      }
    });
    ref.listen(mapSearchProvider, (previous, next) {
      if (previous != null &&
          next == null &&
          ref.read(mapFiltersProvider).activeCount == 0) {
        _resetCamera();
      }
    });

    return Stack(
      children: [
        EventMapView(
          controller: _map,
          groups: values,
          location: here,
          fit: search != null || filters.activeCount > 0
              ? _fit(values, here)
              : null,
          showTiles: widget.showTiles,
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: MaxWidth(
                width: 560,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(child: _HeaderCard(groups: groups)),
                        const SizedBox(width: 10),
                        _FilterButton(count: filters.selectionCount),
                      ],
                    ),
                    if (filters.activeCount > 0) ...[
                      const SizedBox(height: 10),
                      _ActiveFilters(filters: filters),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (groups.hasValue && values.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: GlassCard(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.search_off_rounded, size: 32),
                    const SizedBox(height: 8),
                    Text(
                      filters.activeCount > 0
                          ? 'Bu filtrelere uygun etkinlik bulunamadı.'
                          : 'Gösterilecek etkinlik bulunamadı.',
                    ),
                    if (filters.activeCount > 0)
                      TextButton(
                        onPressed: () =>
                            ref.read(mapFiltersProvider.notifier).clear(),
                        child: const Text('Filtreleri temizle'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        Positioned(
          right: 16,
          bottom: bottomInset + 124 + controlsLift,
          child: Column(
            children: [
              GlassIconButton(
                icon: Icons.center_focus_strong_rounded,
                tooltip: 'Şehir merkezine dön',
                onPressed: () => _map.move(izmirCenter, _initialZoom),
              ),
              const SizedBox(height: 10),
              GlassIconButton(
                icon: Icons.add_rounded,
                tooltip: 'Yakınlaştır',
                onPressed: () => _zoomBy(1),
              ),
              const SizedBox(height: 10),
              GlassIconButton(
                icon: Icons.remove_rounded,
                tooltip: 'Uzaklaştır',
                onPressed: () => _zoomBy(-1),
              ),
            ],
          ),
        ),
        if (widget.showTiles)
          Positioned(
            right: 10,
            bottom: bottomInset + 92 + controlsLift,
            child: const MapAttribution(),
          ),
        if (hourBar)
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomInset + 96,
            child: MaxWidth(width: 560, child: _HourBar(filters: filters)),
          ),
      ],
    );
  }

  void _zoomBy(double delta) {
    final camera = _map.camera;
    _map.move(camera.center, (camera.zoom + delta).clamp(8.0, 18.0));
  }
}

class _HeaderCard extends ConsumerWidget {
  const _HeaderCard({required this.groups});
  final AsyncValue<List<VenueGroup>> groups;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final search = ref.watch(mapSearchProvider);
    final text = Theme.of(context).textTheme;
    final subtitle = switch (groups) {
      AsyncData(:final value) when value.isEmpty => 'Etkinlik bulunamadı',
      AsyncData(:final value) =>
        '${value.fold(0, (n, g) => n + g.events.length)} etkinlik · ${value.length} mekân',
      AsyncError(:final error) => error.toString(),
      _ => 'Etkinlikler yükleniyor…',
    };
    // Elle seçilen filtreler kartın altında çip olarak gösterilir.
    final labels = search?.labels ?? const <String>[];
    return GlassCard(
      radius: 24,
      opacity: 0.9,
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      child: Row(
        children: [
          Icon(
            search == null ? Icons.map_rounded : Icons.auto_awesome_rounded,
            color: AppColors.coral,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  search?.query ?? 'İzmir etkinlikleri',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleSmall,
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(
                    color: groups.hasError
                        ? AppColors.error
                        : AppColors.inkSoft,
                  ),
                ),
                if (labels.isNotEmpty)
                  Text(
                    labels.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall,
                  ),
              ],
            ),
          ),
          if (search != null)
            IconButton(
              tooltip: 'Aramayı temizle',
              icon: const Icon(Icons.close_rounded),
              onPressed: () => ref.read(mapSearchProvider.notifier).clear(),
            ),
          if (groups.isLoading)
            const Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (groups.hasError)
            IconButton(
              tooltip: 'Tekrar dene',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () {
                ref.invalidate(upcomingEventsProvider);
                ref.invalidate(mapEventsProvider);
              },
            ),
        ],
      ),
    );
  }
}

/// Başlık kartının yanında yuvarlak filtre butonu; etkin filtre sayısı rozette.
class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: count == 0 ? 'Filtreler' : 'Filtreler ($count etkin)',
    child: Material(
      color: AppColors.coral,
      elevation: 6,
      shadowColor: AppColors.coral.withValues(alpha: 0.45),
      shape: const CircleBorder(
        side: BorderSide(color: Colors.white, width: 2),
      ),
      child: InkWell(
        key: const ValueKey('open-map-filters'),
        customBorder: const CircleBorder(),
        onTap: () => MapFilterSheet.show(context),
        child: SizedBox.square(
          dimension: 56,
          child: Center(
            child: Badge(
              isLabelVisible: count > 0,
              backgroundColor: AppColors.ink,
              offset: const Offset(10, -10),
              label: Text('$count'),
              child: const Icon(Icons.tune_rounded, color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Etkin filtreler: her çipe dokununca yalnızca o filtre kalkar.
class _ActiveFilters extends ConsumerWidget {
  const _ActiveFilters({required this.filters});
  final MapFilters filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(mapFiltersProvider.notifier);
    final chips = <(IconData, Color, String, MapFilters)>[
      if (filters.date != MapDateFilter.upcoming)
        (
          Icons.event_rounded,
          AppColors.plum,
          filters.date.label,
          filters.copyWith(date: MapDateFilter.upcoming),
        ),
      for (final id in filters.categories)
        (
          eventCategoryOf(id).icon,
          eventCategoryOf(id).color,
          eventCategoryOf(id).label,
          filters.copyWith(categories: {...filters.categories}..remove(id)),
        ),
      if (filters.freeOnly)
        (
          Icons.money_off_rounded,
          AppColors.success,
          'Ücretsiz',
          filters.copyWith(freeOnly: false, clearPrice: true),
        )
      else if (filters.maxPrice != null)
        (
          Icons.sell_rounded,
          AppColors.amber,
          '${filters.maxPrice} ₺ ve altı',
          filters.copyWith(clearPrice: true),
        ),
      if (filters.hours case (final from, final to))
        (
          Icons.schedule_rounded,
          AppColors.coral,
          '${_clock(from)}–${_clock(to)}',
          filters.copyWith(clearHours: true),
        ),
      if (filters.radiusKm != null)
        (
          Icons.near_me_rounded,
          AppColors.sky,
          '${filters.radiusKm} km içinde',
          filters.copyWith(clearRadius: true),
        ),
    ];
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.symmetric(vertical: 2),
        children: [
          for (final (icon, color, label, without) in chips)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _RemovableChip(
                icon: icon,
                color: color,
                label: label,
                onRemove: () => notifier.apply(without),
              ),
            ),
          if (chips.length > 1)
            Material(
              color: AppColors.ink,
              shape: const StadiumBorder(),
              child: InkWell(
                key: const ValueKey('clear-map-filters'),
                customBorder: const StadiumBorder(),
                onTap: notifier.clear,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      'Tümünü temizle',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RemovableChip extends StatelessWidget {
  const _RemovableChip({
    required this.icon,
    required this.color,
    required this.label,
    required this.onRemove,
  });
  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$label filtresini kaldır',
    excludeSemantics: true,
    child: Material(
      color: Colors.white.withValues(alpha: 0.95),
      elevation: 3,
      shadowColor: Colors.black.withValues(alpha: 0.2),
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onRemove,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 8, 0),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.close_rounded,
                size: 16,
                color: AppColors.inkSoft,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Gün başından itibaren saat → "19:00"; 24 ve sonrası ertesi günün saati.
String _clock(int hour) => '${(hour % 24).toString().padLeft(2, '0')}:00';

/// Haritanın altında saat aralığı çubuğu: sürükledikçe pinler o saatlerde
/// süren etkinliklere göre süzülür. Yalnızca tek güne bakan seçimlerde çıkar.
class _HourBar extends ConsumerWidget {
  const _HourBar({required this.filters});
  final MapFilters filters;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (lo, hi) = filters.hourBounds!;
    final (from, to) = filters.hours ?? (lo, hi);
    final text = Theme.of(context).textTheme;
    return GlassCard(
      key: const ValueKey('map-hour-bar'),
      radius: 22,
      opacity: 0.92,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(
                Icons.schedule_rounded,
                size: 18,
                color: AppColors.coral,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  filters.hours == null
                      ? '${filters.date.label} · tüm saatler'
                      : '${filters.date.label} · ${_clock(from)}–${_clock(to)}',
                  style: text.titleSmall,
                ),
              ),
              Text(
                'Sürükle',
                style: text.bodySmall?.copyWith(color: AppColors.inkSoft),
              ),
              const SizedBox(width: 8),
            ],
          ),
          RangeSlider(
            key: const ValueKey('map-hour-slider'),
            min: lo.toDouble(),
            max: hi.toDouble(),
            divisions: hi - lo,
            values: RangeValues(from.toDouble(), to.toDouble()),
            labels: RangeLabels(_clock(from), _clock(to)),
            activeColor: AppColors.coral,
            onChanged: (values) {
              final start = values.start.round();
              final end = values.end.round();
              if (end <= start) return;
              final current = ref.read(mapFiltersProvider);
              ref
                  .read(mapFiltersProvider.notifier)
                  .apply(
                    start == lo && end == hi
                        ? current.copyWith(clearHours: true)
                        : current.copyWith(hours: (start, end)),
                  );
            },
          ),
        ],
      ),
    );
  }
}
