import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../search/application/search_providers.dart';
import '../../map/application/map_filter_provider.dart';
import '../data/events_repository.dart';
import '../domain/event.dart';
import '../domain/event_detail.dart';

/// main.dart içinde Supabase ya da demo repository ile override edilir.
final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) =>
      throw UnimplementedError('eventsRepositoryProvider override edilmedi'),
);

/// Saat kaynağı; testlerde sabit bir anla override edilir.
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Şu andan itibaren şehir genelindeki yayınlanmış etkinlikler.
/// Harita ve ana sayfa aynı veri kaynağını kullanır.
final upcomingEventsProvider = FutureProvider<List<MapEvent>>((ref) {
  final now = ref.read(clockProvider)();
  return ref.read(eventsRepositoryProvider).upcoming(from: now);
});

/// Riverpod 3 hataları varsayılan olarak sessizce yeniden dener ve bu sürede
/// ekran yükleniyor görünür. Sunucu hatası hemen gösterilir; kullanıcı
/// "Tekrar dene" ile yeniler.
Duration? _noRetry(int _, Object _) => null;

/// Detay ekranının verisi: tek etkinlik Supabase'den kimliğiyle okunur.
/// Ekran kapanınca atılır; yeniden açılınca güncel hali gelir.
final eventDetailProvider = FutureProvider.autoDispose
    .family<EventDetail?, String>(
      (ref, id) => ref.read(eventsRepositoryProvider).detail(id),
      retry: _noRetry,
    );

/// Filtreler RPC'de de uygulanır; 500 sonuç sınırı öncesinde daraltılır.
final mapEventsProvider = FutureProvider<List<MapEvent>>((ref) {
  // Saat aralığı cihazda uygulanır; çubuk sürüklenirken istek tekrarlanmaz.
  final filters = ref.watch(mapFiltersProvider.select((f) => f.withoutHours));
  if (filters.activeCount == 0) return ref.watch(upcomingEventsProvider.future);
  final (from, to) = filters.window(ref.read(clockProvider)());
  return ref
      .read(eventsRepositoryProvider)
      .upcoming(
        from: from,
        to: to,
        categories: filters.categories,
        maxPrice: filters.freeOnly ? 0 : filters.maxPrice,
        location: filters.radiusKm == null ? null : filters.location,
        radiusM: filters.radiusKm == null ? null : filters.radiusKm! * 1000,
      );
});

/// Haritada pin olarak gösterilen mekân grupları. Bir arama sonucu haritaya
/// gönderildiyse yalnızca onun etkinlikleri gösterilir.
final venueGroupsProvider = Provider<AsyncValue<List<VenueGroup>>>((ref) {
  final search = ref.watch(mapSearchProvider);
  final filters = ref.watch(mapFiltersProvider);
  final now = ref.read(clockProvider)();
  final source = search != null
      ? AsyncData(search.events)
      : ref.watch(mapEventsProvider);
  return source.whenData(
    (events) => VenueGroup.fromEvents(filters.apply(events, now)),
  );
});
