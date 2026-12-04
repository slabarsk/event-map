import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:latlong2/latlong.dart';

import '../domain/event.dart';
import '../domain/event_detail.dart';
import 'events_repository.dart';

/// Etkinlikleri `events_near` RPC'si üzerinden okur. RPC `security invoker`
/// olduğu için RLS geçerlidir: yalnızca yayınlanmış etkinlikler gelir.
class SupabaseEventsRepository implements EventsRepository {
  SupabaseEventsRepository(this._client);
  final SupabaseClient _client;

  @override
  Future<List<MapEvent>> upcoming({
    required DateTime from,
    DateTime? to,
    Set<String> categories = const {},
    int? maxPrice,
    LatLng? location,
    int? radiusM,
  }) async {
    try {
      final rows = await _client.rpc<List<dynamic>>(
        'events_near',
        params: {
          'p_from': from.toUtc().toIso8601String(),
          'p_to': to?.toUtc().toIso8601String(),
          if (categories.isNotEmpty) 'p_categories': categories.toList(),
          'p_max_price': ?maxPrice,
          if (location != null) ...{
            'p_lat': location.latitude,
            'p_lng': location.longitude,
            'p_radius_m': radiusM ?? 5000,
          },
        },
      );
      return [
        for (final row in rows) MapEvent.fromRow(row as Map<String, dynamic>),
      ];
    } on PostgrestException catch (e) {
      // PGRST202: fonksiyon yok, yani etkinlik migration'ları bu projeye
      // henüz uygulanmamış.
      if (e.code == 'PGRST202') {
        throw const EventsFailure(
          'Etkinlik verisi henüz hazır değil (events_near bulunamadı).',
        );
      }
      throw const EventsFailure('Etkinlikler yüklenemedi.');
    }
  }

  @override
  Future<EventDetail?> detail(String id) async {
    try {
      final rows = await _client.rpc<List<dynamic>>(
        'event_detail',
        params: {'p_event_id': id},
      );
      if (rows.isEmpty) return null;
      return EventDetail.fromRow(rows.first as Map<String, dynamic>);
    } on PostgrestException catch (e) {
      // 22P02: adres çubuğundan gelen kimlik uuid değil; böyle bir etkinlik yok.
      if (e.code == '22P02') return null;
      if (e.code == 'PGRST202') {
        throw const EventsFailure(
          'Etkinlik ayrıntısı henüz hazır değil (event_detail bulunamadı).',
        );
      }
      throw const EventsFailure('Etkinlik yüklenemedi.');
    }
  }
}
