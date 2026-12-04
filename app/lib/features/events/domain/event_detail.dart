import 'event.dart';

/// Etkinliğin geldiği bir kaynak sayfa (ör. "Biletinial" + sayfa adresi).
class EventSourceLink {
  const EventSourceLink({required this.name, required this.url});

  final String name;
  final String url;
}

/// Detay ekranının verisi: `event_detail` RPC'sinin tek satırı. Alanlar
/// `events_near` ile aynıdır, ek olarak etkinliğin kaynakları gelir.
class EventDetail {
  const EventDetail({required this.event, this.sources = const []});

  final MapEvent event;
  final List<EventSourceLink> sources;

  factory EventDetail.fromRow(Map<String, dynamic> row) => EventDetail(
    event: MapEvent.fromRow(row),
    sources: [
      for (final s in (row['sources'] as List<dynamic>? ?? const []))
        if (s is Map<String, dynamic> &&
            s['url'] is String &&
            (s['url'] as String).isNotEmpty)
          EventSourceLink(
            name: (s['name'] as String?) ?? (s['url'] as String),
            url: s['url'] as String,
          ),
    ],
  );
}
