import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/map/application/map_filter_provider.dart';
import 'package:event_map/features/map/domain/map_filters.dart';
import 'package:event_map/features/map/domain/venue_cluster.dart';
import 'package:event_map/features/search/application/search_providers.dart';
import 'package:event_map/features/search/domain/search_result.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

final _now = DateTime.utc(2026, 11, 27, 7); // Cuma 10:00, İstanbul.

MapEvent _event(
  String id, {
  String category = 'concert',
  double? min,
  double? max,
  DateTime? start,
  DateTime? end,
  double lat = 38.43,
  double lng = 27.14,
}) => MapEvent(
  id: id,
  title: id,
  startsAt: start ?? DateTime.utc(2026, 11, 27, 18),
  endsAt: end,
  category: category,
  priceMin: min,
  priceMax: max,
  venueId: id,
  venueName: id,
  lat: lat,
  lng: lng,
);

void main() {
  group('Harita filtreleri', () {
    test('kategori ve ücretsiz filtresi birlikte çalışır; fiyat aralığı ücretsiz sayılmaz', () {
      final events = [
        _event('free-concert', min: 0, max: 0),
        _event('range', min: 0, max: 500),
        _event('unknown'),
        _event('free-theatre', category: 'theatre', min: 0),
      ];
      const filters = MapFilters(categories: {'concert'}, freeOnly: true);
      expect(filters.apply(events, _now).map((e) => e.id), ['free-concert']);
    });

    test(
      'fiyat sınırı başlangıç fiyatını kullanır, bilinmeyen fiyatı dışlar',
      () {
        final events = [
          _event('at-cap', min: 250, max: 500),
          _event('expensive', min: 251),
          _event('max-only', max: 100),
          _event('unknown'),
        ];
        expect(
          const MapFilters(maxPrice: 250).apply(events, _now).map((e) => e.id),
          ['at-cap', 'max-only'],
        );
      },
    );

    test('bugün ve yarın İstanbul gece yarısında ayrılır', () {
      final events = [
        _event(
          'today',
          start: DateTime.utc(2026, 11, 27, 20, 59),
          end: DateTime.utc(2026, 11, 27, 21),
        ),
        _event('tomorrow', start: DateTime.utc(2026, 11, 27, 21)),
      ];
      expect(
        const MapFilters(date: MapDateFilter.today)
            .apply(events, _now)
            .map((e) => e.id),
        ['today'],
      );
      expect(
        const MapFilters(date: MapDateFilter.tomorrow)
            .apply(events, _now)
            .map((e) => e.id),
        ['tomorrow'],
      );
    });

    test('bu akşam devam eden etkinliği tutar, 03:00 sınırındakini dışlar', () {
      final events = [
        _event(
          'afternoon',
          start: DateTime.utc(2026, 11, 27, 10),
          end: DateTime.utc(2026, 11, 27, 12),
        ),
        _event(
          'ongoing',
          start: DateTime.utc(2026, 11, 27, 13),
          end: DateTime.utc(2026, 11, 27, 15),
        ),
        _event('evening'),
        _event('at-three', start: DateTime.utc(2026, 11, 28)),
      ];
      expect(
        const MapFilters(date: MapDateFilter.tonight)
            .apply(events, _now)
            .map((e) => e.id),
        ['ongoing', 'evening'],
      );
    });

    test('gece 01:00 için bu akşam önceki günün gecesidir', () {
      final now = DateTime.utc(2026, 11, 27, 22);
      final (from, to) = const MapFilters(date: MapDateFilter.tonight)
          .window(now);
      expect(from, now);
      expect(to, DateTime.utc(2026, 11, 28));
    });

    test('hafta sonu cuma 17:00–pazartesi 00:00 aralığıdır', () {
      final filters = const MapFilters(date: MapDateFilter.weekend);
      final (from, to) = filters.window(_now);
      expect(from, DateTime.utc(2026, 11, 27, 14));
      expect(to, DateTime.utc(2026, 11, 29, 21));
      final sunday = DateTime.utc(2026, 11, 29, 12);
      expect(filters.window(sunday), (sunday, to));
    });

    test('mesafe gerçek koordinatlardan hesaplanır, konumsuz uygulanmaz', () {
      final events = [_event('near'), _event('far', lat: 38.50)];
      const filters = MapFilters(radiusKm: 2, location: LatLng(38.43, 27.14));
      expect(filters.apply(events, _now).map((e) => e.id), ['near']);
      expect(const MapFilters(radiusKm: 2).apply(events, _now), isEmpty);
    });

    test('elle seçilen filtre arama sonucu ile kesişir', () {
      final container = ProviderContainer(
        overrides: [clockProvider.overrideWithValue(() => _now)],
      );
      addTearDown(container.dispose);
      container
          .read(mapSearchProvider.notifier)
          .show(
            SearchResult(
              query: 'konser',
              labels: const ['Konser'],
              events: [_event('free', min: 0), _event('paid', min: 200)],
            ),
          );
      container
          .read(mapFiltersProvider.notifier)
          .apply(const MapFilters(freeOnly: true));
      expect(
        container.read(venueGroupsProvider).requireValue.single.first.id,
        'free',
      );
      container.read(mapFiltersProvider.notifier).clear();
      expect(container.read(venueGroupsProvider).requireValue, hasLength(2));
      expect(container.read(mapSearchProvider), isNotNull);
    });
  });

  test('MapFilters değerce karşılaştırılır; kategori sırası önemsizdir', () {
    const a = MapFilters(
      date: MapDateFilter.tonight,
      categories: {'concert', 'theatre'},
      maxPrice: 250,
      radiusKm: 5,
      location: LatLng(38.43, 27.14),
    );
    const b = MapFilters(
      date: MapDateFilter.tonight,
      categories: {'theatre', 'concert'},
      maxPrice: 250,
      radiusKm: 5,
      location: LatLng(38.43, 27.14),
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a == a.copyWith(radiusKm: 10), isFalse);
    expect(a == a.copyWith(categories: {'concert'}), isFalse);
    expect(a.activeCount, 4);
    expect(a.selectionCount, 5);
  });

  group('Saat aralığı', () {
    // _now: cuma 10:00 İstanbul. Saatler İstanbul'a göre, UTC = İstanbul − 3.
    test('aralıkla kesişen etkinlik görünür; bitişi yoksa üç saat sayılır', () {
      final events = [
        _event(
          'early',
          start: DateTime.utc(2026, 11, 27, 14),
          end: DateTime.utc(2026, 11, 27, 16),
        ),
        _event(
          'spans',
          start: DateTime.utc(2026, 11, 27, 15),
          end: DateTime.utc(2026, 11, 27, 18),
        ),
        _event('no-end', start: DateTime.utc(2026, 11, 27, 15, 30)),
        _event('late', start: DateTime.utc(2026, 11, 27, 20, 30)),
      ];
      const filters = MapFilters(date: MapDateFilter.tonight, hours: (20, 23));
      expect(filters.apply(events, _now).map((e) => e.id), ['spans', 'no-end']);
    });

    test('bu akşam aralığı gece yarısını geçebilir', () {
      final events = [
        _event(
          'before-midnight',
          start: DateTime.utc(2026, 11, 27, 19),
          end: DateTime.utc(2026, 11, 27, 20, 30),
        ),
        _event('after-midnight', start: DateTime.utc(2026, 11, 27, 21, 30)),
      ];
      const filters = MapFilters(date: MapDateFilter.tonight, hours: (24, 27));
      expect(filters.apply(events, _now).map((e) => e.id), ['after-midnight']);
    });

    test('geçmiş saat şimdiden, aralık günün penceresinden taşmaz', () {
      const filters = MapFilters(date: MapDateFilter.today, hours: (6, 12));
      expect(filters.visibleWindow(_now), (
        _now,
        DateTime.utc(2026, 11, 27, 9),
      ));
      expect(filters.window(_now), (
        _now,
        DateTime.utc(2026, 11, 27, 21),
      ), reason: 'sunucuya giden pencere günün tamamı kalır');
      const tomorrow = MapFilters(date: MapDateFilter.tomorrow, hours: (9, 12));
      expect(tomorrow.visibleWindow(_now), (
        DateTime.utc(2026, 11, 28, 6),
        DateTime.utc(2026, 11, 28, 9),
      ));
    });

    test('çubuk yalnızca tek günlük seçimlerde; gün değişince sıfırlanır', () {
      expect(const MapFilters().hourBounds, isNull);
      expect(const MapFilters(date: MapDateFilter.weekend).hourBounds, isNull);
      expect(const MapFilters(date: MapDateFilter.today).hourBounds, (6, 24));
      expect(const MapFilters(date: MapDateFilter.tonight).hourBounds, (
        17,
        27,
      ));
      const filters = MapFilters(date: MapDateFilter.tonight, hours: (20, 23));
      expect(filters.activeCount, 2);
      expect(filters.copyWith(freeOnly: true).hours, (20, 23));
      expect(filters.copyWith(date: MapDateFilter.tonight).hours, (20, 23));
      expect(filters.copyWith(date: MapDateFilter.tomorrow).hours, isNull);
      expect(
        filters.withoutHours,
        const MapFilters(date: MapDateFilter.tonight),
      );
      expect(filters == filters.copyWith(hours: (20, 22)), isFalse);
    });
  });

  group('Pin kümeleme', () {
    final groups = [
      VenueGroup([_event('a')]),
      VenueGroup([_event('b')]),
      VenueGroup([_event('c')]),
    ];

    test(
      'komşu hücrelerdeki yakın pinleri birleştirir, uzak pini ayrı tutar',
      () {
        final points = {
          'a': const Offset(55, 0),
          'b': const Offset(57, 0),
          'c': const Offset(300, 0),
        };
        final clusters = VenueCluster.build(groups, (g) => points[g.venueId]!);
        expect(clusters.map((c) => c.groups.length), [2, 1]);
      },
    );

    test('zoom arttıkça uzaklaşan pinler ayrılır', () {
      Offset project(VenueGroup g) => Offset(g.venueId == 'a' ? 0 : 40, 0);
      expect(
        VenueCluster.build(groups.take(2).toList(), project),
        hasLength(1),
      );
      expect(
        VenueCluster.build(groups.take(2).toList(), (g) => project(g) * 4),
        hasLength(2),
      );
    });

    test('kaynak sırası küme üyelerini değiştirmez', () {
      Offset project(VenueGroup g) => Offset(g.venueId.codeUnitAt(0) * 10, 0);
      final forward = VenueCluster.build(groups, project);
      final reverse = VenueCluster.build(groups.reversed.toList(), project);
      expect(
        forward.map((c) => c.groups.map((g) => g.venueId).join(',')),
        reverse.map((c) => c.groups.map((g) => g.venueId).join(',')),
      );
    });
  });
}
