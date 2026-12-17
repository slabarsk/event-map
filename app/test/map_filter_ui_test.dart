import 'package:event_map/core/location/location_service.dart';
import 'package:event_map/features/events/application/events_providers.dart';
import 'package:event_map/features/events/data/demo_events_repository.dart';
import 'package:event_map/features/events/domain/event.dart';
import 'package:event_map/features/home/presentation/event_map_preview.dart';
import 'package:event_map/features/map/application/map_filter_provider.dart';
import 'package:event_map/features/map/domain/map_filters.dart';
import 'package:event_map/features/map/presentation/map_screen.dart';
import 'package:event_map/features/map/presentation/widgets/event_map_view.dart';
import 'package:flutter_map/flutter_map.dart' show MapCamera, MarkerLayer;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

class _Location implements LocationService {
  _Location(this.result);
  LatLng? result;
  int requests = 0;
  @override
  Future<LatLng?> current() async {
    requests++;
    return result;
  }
}

final _now = DateTime.utc(2026, 11, 27, 7);

class _CountingRepository extends DemoEventsRepository {
  _CountingRepository() : super(clock: () => _now);
  int calls = 0;

  @override
  Future<List<MapEvent>> upcoming({
    required DateTime from,
    DateTime? to,
    Set<String> categories = const {},
    int? maxPrice,
    LatLng? location,
    int? radiusM,
  }) {
    calls++;
    return super.upcoming(
      from: from,
      to: to,
      categories: categories,
      maxPrice: maxPrice,
      location: location,
      radiusM: radiusM,
    );
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  LocationService? location,
  DemoEventsRepository? repository,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final container = ProviderContainer(
    overrides: [
      eventsRepositoryProvider.overrideWithValue(
        repository ?? DemoEventsRepository(clock: () => _now),
      ),
      clockProvider.overrideWithValue(() => _now),
      if (location != null) locationServiceProvider.overrideWithValue(location),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(body: MapScreen(showTiles: false)),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('open-map-filters')));
  await tester.pumpAndSettle();
}

Future<void> _pickRadiusAndApply(WidgetTester tester, String label) async {
  await _openFilters(tester);
  final distance = find.widgetWithText(ChoiceChip, label);
  await tester.ensureVisible(distance);
  await tester.tap(distance);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('apply-map-filters')));
  await tester.pumpAndSettle();
}

/// Yatay kayan çip satırında ekran dışındaki çipe önce kaydırılır.
Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

MapCamera _camera(WidgetTester tester) =>
    MapCamera.of(tester.element(find.byType(MarkerLayer).last));

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    await initializeDateFormatting('tr');
  });
  setUp(() {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if ('${details.exception}'.contains('GoogleFonts')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
  });

  testWidgets('filtreler uygulanır, tekrar açılınca korunur ve temizlenir', (
    tester,
  ) async {
    final container = await _pump(tester);
    await _openFilters(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yarın'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilterChip, 'Konser'));
    await tester.tap(find.widgetWithText(FilterChip, 'Konser'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-map-filters')));
    await tester.pumpAndSettle();
    expect(container.read(mapFiltersProvider).date, MapDateFilter.tomorrow);
    expect(container.read(mapFiltersProvider).categories, {'concert'});
    expect(find.byTooltip('Filtreler (2 etkin)'), findsOneWidget);
    expect(find.text('Yarın'), findsOneWidget);
    expect(find.text('Konser'), findsOneWidget);
    await _openFilters(tester);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Yarın'))
          .selected,
      isTrue,
    );
    await tester.tap(find.byTooltip('Kapat'));
    await tester.pumpAndSettle();
    await _tapVisible(tester, find.byKey(const ValueKey('clear-map-filters')));
    expect(container.read(mapFiltersProvider).activeCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panel kapatılırsa taslak seçimler uygulanmaz', (tester) async {
    final container = await _pump(tester);
    await _openFilters(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Bugün'));
    await tester.tap(find.byTooltip('Kapat'));
    await tester.pumpAndSettle();
    expect(container.read(mapFiltersProvider).activeCount, 0);
  });

  testWidgets('mesafe için izin reddedilirse filtre sessizce uygulanmaz', (
    tester,
  ) async {
    final location = _Location(null);
    final container = await _pump(tester, location: location);
    expect(location.requests, 0);
    await _openFilters(tester);
    final distance = find.widgetWithText(ChoiceChip, '5 km');
    await tester.ensureVisible(distance);
    await tester.tap(distance);
    await tester.pumpAndSettle();
    expect(location.requests, 1);
    expect(find.textContaining('Konum alınamadı.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('apply-map-filters')));
    await tester.pumpAndSettle();
    expect(container.read(mapFiltersProvider).radiusKm, isNull);
  });

  testWidgets('mesafe seçilince cihaz konumu ile filtrelenir', (tester) async {
    final location = _Location(const LatLng(38.43, 27.14));
    final container = await _pump(tester, location: location);
    await _openFilters(tester);
    final distance = find.widgetWithText(ChoiceChip, '2 km');
    await tester.ensureVisible(distance);
    await tester.tap(distance);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-map-filters')));
    await tester.pumpAndSettle();
    expect(container.read(mapFiltersProvider).radiusKm, 2);
    expect(find.byKey(const ValueKey('my-location')), findsOneWidget);
    final events = container
        .read(venueGroupsProvider)
        .requireValue
        .expand((g) => g.events);
    expect(events, isNotEmpty);
    expect(
      events.every(
        (e) =>
            const Distance().as(
              LengthUnit.Meter,
              location.result!,
              LatLng(e.lat, e.lng),
            ) <=
            2000,
      ),
      isTrue,
    );
  });

  testWidgets(
    'önizleme gerçek etkinlik/mekân sayısını gösterir ve haritayı açar',
    (tester) async {
      var opened = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            eventsRepositoryProvider.overrideWithValue(
              DemoEventsRepository(clock: () => _now),
            ),
            clockProvider.overrideWithValue(() => _now),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: EventMapPreview(
                showTiles: false,
                onOpen: () => opened = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('12 etkinlik · 8 mekân'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home-map-preview')));
      expect(opened, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('boş filtre sonucu temizlenince etkinlikler geri gelir', (
    tester,
  ) async {
    final container = await _pump(tester);
    container
        .read(mapFiltersProvider.notifier)
        .apply(const MapFilters(categories: {'nonexistent'}));
    await tester.pumpAndSettle();
    expect(
      find.text('Bu filtrelere uygun etkinlik bulunamadı.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Filtreleri temizle'));
    await tester.pumpAndSettle();
    expect(container.read(venueGroupsProvider).requireValue, isNotEmpty);
    expect(find.text('Bu filtrelere uygun etkinlik bulunamadı.'), findsNothing);
  });

  testWidgets('aynı koordinattaki mekânlar en yüksek zoomda da açılır', (
    tester,
  ) async {
    MapEvent event(String id) => MapEvent(
      id: id,
      title: 'Etkinlik $id',
      startsAt: _now.add(const Duration(hours: 10)),
      category: 'concert',
      venueId: id,
      venueName: 'Mekân $id',
      lat: 38.43,
      lng: 27.14,
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: EventMapView(
              groups: [
                VenueGroup([event('a')]),
                VenueGroup([event('b')]),
              ],
              showTiles: false,
              initialZoom: 18,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('2 mekânı göster'));
    await tester.pumpAndSettle();
    expect(find.text('Mekân a'), findsOneWidget);
    expect(find.text('Mekân b'), findsOneWidget);
    await tester.tap(find.text('Mekân b'));
    await tester.pumpAndSettle();
    expect(find.text('Etkinlik b'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'panel yeniden açılınca konum tazelenir, aynı panelde tekrar sorulmaz',
    (tester) async {
      final location = _Location(const LatLng(38.43, 27.14));
      final container = await _pump(tester, location: location);
      await _pickRadiusAndApply(tester, '2 km');
      expect(location.requests, 1);

      // Kullanıcı yer değiştirdi; yeni panelde ilk mesafe seçimi konumu yeniler.
      location.result = const LatLng(38.46, 27.21);
      await _openFilters(tester);
      for (final label in ['5 km', '10 km']) {
        final chip = find.widgetWithText(ChoiceChip, label);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }
      expect(location.requests, 2);
      await tester.tap(find.byKey(const ValueKey('apply-map-filters')));
      await tester.pumpAndSettle();
      expect(container.read(mapFiltersProvider).radiusKm, 10);
      expect(
        container.read(mapFiltersProvider).location,
        const LatLng(38.46, 27.21),
      );
    },
  );

  testWidgets('filtreler sıfırlanınca kamera şehir merkezine döner', (
    tester,
  ) async {
    await _pump(tester, location: _Location(const LatLng(38.46, 27.21)));
    expect(_camera(tester).center, izmirCenter);
    await _pickRadiusAndApply(tester, '2 km');
    expect(_camera(tester).zoom, greaterThan(12));
    // Tek filtre çipine dokunmak o filtreyi kaldırır.
    await tester.tap(find.text('2 km içinde'));
    await tester.pumpAndSettle();
    expect(_camera(tester).center, izmirCenter);
    expect(_camera(tester).zoom, 12);
  });

  testWidgets('aynı filtreler tekrar uygulanınca sorgu yinelenmez', (
    tester,
  ) async {
    final repository = _CountingRepository();
    final container = await _pump(tester, repository: repository);
    final notifier = container.read(mapFiltersProvider.notifier);
    notifier.apply(const MapFilters(categories: {'concert', 'theatre'}));
    await tester.pumpAndSettle();
    final calls = repository.calls;
    notifier.apply(const MapFilters(categories: {'theatre', 'concert'}));
    await tester.pumpAndSettle();
    expect(repository.calls, calls);
  });

  testWidgets('etkin filtre çipi yalnızca kendi filtresini kaldırır', (
    tester,
  ) async {
    final container = await _pump(tester);
    container
        .read(mapFiltersProvider.notifier)
        .apply(
          const MapFilters(
            date: MapDateFilter.tomorrow,
            categories: {'concert', 'theatre'},
            freeOnly: true,
          ),
        );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Filtreler (4 etkin)'), findsOneWidget);
    await _tapVisible(tester, find.text('Tiyatro'));
    var filters = container.read(mapFiltersProvider);
    expect(filters.categories, {'concert'});
    expect(filters.date, MapDateFilter.tomorrow);
    expect(filters.freeOnly, isTrue);
    await _tapVisible(tester, find.text('Ücretsiz'));
    filters = container.read(mapFiltersProvider);
    expect(filters.freeOnly, isFalse);
    expect(filters.activeCount, 2);
    expect(find.byKey(const ValueKey('clear-map-filters')), findsOneWidget);
    await _tapVisible(tester, find.byKey(const ValueKey('clear-map-filters')));
    expect(container.read(mapFiltersProvider).activeCount, 0);
    expect(find.byTooltip('Filtreler'), findsOneWidget);
  });

  testWidgets(
    'saat çubuğu tek günlük seçimde çıkar, sürüklenince sorgu yinelenmez',
    (tester) async {
      final repository = _CountingRepository();
      final container = await _pump(tester, repository: repository);
      final notifier = container.read(mapFiltersProvider.notifier);
      final bar = find.byKey(const ValueKey('map-hour-bar'));
      expect(bar, findsNothing);

      notifier.apply(const MapFilters(date: MapDateFilter.weekend));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);

      notifier.apply(const MapFilters(date: MapDateFilter.tonight));
      await tester.pumpAndSettle();
      expect(bar, findsOneWidget);
      expect(find.text('Bu akşam · tüm saatler'), findsOneWidget);
      final calls = repository.calls;

      final slider = tester.getRect(
        find.byKey(const ValueKey('map-hour-slider')),
      );
      await tester.dragFrom(
        Offset(slider.left + 24, slider.center.dy),
        Offset(slider.width / 2, 0),
      );
      await tester.pumpAndSettle();
      final hours = container.read(mapFiltersProvider).hours;
      expect(hours, isNotNull);
      expect(hours!.$1, greaterThan(17));
      expect(hours.$2, 27);
      expect(repository.calls, calls);
      expect(find.byTooltip('Filtreler (2 etkin)'), findsOneWidget);

      await _tapVisible(tester, find.text('${hours.$1}:00–03:00'));
      expect(container.read(mapFiltersProvider).hours, isNull);
      expect(container.read(mapFiltersProvider).date, MapDateFilter.tonight);
      expect(find.text('Bu akşam · tüm saatler'), findsOneWidget);
    },
  );
}
