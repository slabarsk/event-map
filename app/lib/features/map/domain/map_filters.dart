import 'package:latlong2/latlong.dart';

import '../../events/domain/event.dart';
import '../../events/domain/event_format.dart';

enum MapDateFilter {
  upcoming('Yaklaşan'),
  today('Bugün'),
  tonight('Bu akşam'),
  tomorrow('Yarın'),
  weekend('Hafta sonu');

  const MapDateFilter(this.label);
  final String label;
}

/// Arama sonuçlarına da uygulanabilen, cihazda tutulan harita seçimleri.
class MapFilters {
  const MapFilters({
    this.date = MapDateFilter.upcoming,
    this.categories = const {},
    this.freeOnly = false,
    this.maxPrice,
    this.radiusKm,
    this.location,
    this.hours,
  });

  final MapDateFilter date;
  final Set<String> categories;
  final bool freeOnly;
  final int? maxPrice;
  final int? radiusKm;
  final LatLng? location;

  /// Saat çubuğunda seçilen aralık: seçili günün başından itibaren saat
  /// (17, 27 = 17:00–ertesi 03:00). null: günün tamamı.
  final (int, int)? hours;

  /// Saat çubuğunun uçları. Yalnızca tek güne bakan seçimlerde var.
  (int, int)? get hourBounds => switch (date) {
    MapDateFilter.today || MapDateFilter.tomorrow => (6, 24),
    MapDateFilter.tonight => (17, 27),
    MapDateFilter.upcoming || MapDateFilter.weekend => null,
  };

  /// Sunucuya giden kısım: saat aralığı cihazda uygulanır, çubuk
  /// sürüklenirken yeni istek gitmez.
  MapFilters get withoutHours => copyWith(clearHours: true);

  /// Aynı seçim yeniden uygulanınca sağlayıcılar tetiklenmez, RPC tekrar gitmez.
  @override
  bool operator ==(Object other) =>
      other is MapFilters &&
      other.date == date &&
      other.categories.length == categories.length &&
      other.categories.containsAll(categories) &&
      other.freeOnly == freeOnly &&
      other.maxPrice == maxPrice &&
      other.radiusKm == radiusKm &&
      other.location == location &&
      other.hours == hours;

  @override
  int get hashCode => Object.hash(
    date,
    Object.hashAllUnordered(categories),
    freeOnly,
    maxPrice,
    radiusKm,
    location,
    hours,
  );

  int get activeCount =>
      (date == MapDateFilter.upcoming ? 0 : 1) +
      (categories.isEmpty ? 0 : 1) +
      (freeOnly || maxPrice != null ? 1 : 0) +
      (radiusKm == null ? 0 : 1) +
      (hours == null ? 0 : 1);

  /// Kullanıcının gördüğü seçim sayısı: her kategori ayrı sayılır.
  int get selectionCount =>
      activeCount - (categories.isEmpty ? 0 : 1) + categories.length;

  MapFilters copyWith({
    MapDateFilter? date,
    Set<String>? categories,
    bool? freeOnly,
    int? maxPrice,
    bool clearPrice = false,
    int? radiusKm,
    bool clearRadius = false,
    LatLng? location,
    (int, int)? hours,
    bool clearHours = false,
  }) => MapFilters(
    date: date ?? this.date,
    categories: Set.unmodifiable(categories ?? this.categories),
    freeOnly: freeOnly ?? this.freeOnly,
    maxPrice: clearPrice ? null : maxPrice ?? this.maxPrice,
    radiusKm: clearRadius ? null : radiusKm ?? this.radiusKm,
    location: clearRadius ? null : location ?? this.location,
    // Gün değişince eski saat aralığı anlamını yitirir.
    hours: clearHours || (date != null && date != this.date)
        ? null
        : hours ?? this.hours,
  );

  /// Gün sınırları cihaz saat diliminden bağımsız, İstanbul saatindedir.
  (DateTime, DateTime?) window(DateTime now) {
    final day = EventFormat.istanbulDayStart(now);
    final local = EventFormat.toIstanbul(now);
    DateTime later(DateTime value) => value.isAfter(now) ? value : now;
    switch (date) {
      case MapDateFilter.upcoming:
        return (now, null);
      case MapDateFilter.today:
        return (now, day.add(const Duration(days: 1)));
      case MapDateFilter.tomorrow:
        return (
          day.add(const Duration(days: 1)),
          day.add(const Duration(days: 2)),
        );
      case MapDateFilter.tonight:
        final evening = local.hour < 3
            ? day.subtract(const Duration(days: 1))
            : day;
        return (
          later(evening.add(const Duration(hours: 17))),
          evening.add(const Duration(hours: 27)),
        );
      case MapDateFilter.weekend:
        // Cuma 17:00–pazartesi 00:00; hafta sonunda mevcut hafta sonu.
        final monday = day.add(Duration(days: 8 - local.weekday));
        return (
          later(monday.subtract(const Duration(days: 3, hours: -17))),
          monday,
        );
    }
  }

  /// Saat çubuğunun sıfır noktası: seçili günün (bu akşam için akşamın
  /// ait olduğu günün) İstanbul'daki başlangıcı.
  DateTime? _hourOrigin(DateTime now) {
    final day = EventFormat.istanbulDayStart(now);
    return switch (date) {
      MapDateFilter.today => day,
      MapDateFilter.tomorrow => day.add(const Duration(days: 1)),
      MapDateFilter.tonight =>
        EventFormat.toIstanbul(now).hour < 3
            ? day.subtract(const Duration(days: 1))
            : day,
      MapDateFilter.upcoming || MapDateFilter.weekend => null,
    };
  }

  /// [window] saat aralığıyla daraltılmış hali; haritada gösterilen budur.
  (DateTime, DateTime?) visibleWindow(DateTime now) {
    final (from, to) = window(now);
    final range = hours;
    final origin = _hourOrigin(now);
    if (range == null || origin == null) return (from, to);
    final start = origin.add(Duration(hours: range.$1));
    final end = origin.add(Duration(hours: range.$2));
    return (
      start.isAfter(from) ? start : from,
      to == null || end.isBefore(to) ? end : to,
    );
  }

  List<MapEvent> apply(Iterable<MapEvent> events, DateTime now) {
    final (from, to) = visibleWindow(now);
    const distance = Distance();
    return events.where((e) {
      final end = e.endsAt ?? e.startsAt.add(const Duration(hours: 3));
      if (!end.isAfter(from) || (to != null && !e.startsAt.isBefore(to))) {
        return false;
      }
      if (categories.isNotEmpty && !categories.contains(e.category)) {
        return false;
      }
      if (freeOnly && !e.isFree) return false;
      final price = e.priceMin ?? e.priceMax;
      if (!freeOnly &&
          maxPrice != null &&
          (price == null || price > maxPrice!)) {
        return false;
      }
      if (radiusKm != null) {
        final here = location;
        if (here == null ||
            distance.as(LengthUnit.Meter, here, LatLng(e.lat, e.lng)) >
                radiusKm! * 1000) {
          return false;
        }
      }
      return true;
    }).toList();
  }
}
