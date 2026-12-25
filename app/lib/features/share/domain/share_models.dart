import 'dart:convert';
import 'dart:typed_data';

import '../../organizer/domain/organizer_event.dart';

/// Kullanıcının uygulamaya verdiği gönderi: Instagram bağlantısı, afiş ya da
/// ekran görüntüsü ve isteğe bağlı açıklama metni. Paylaşım menüsünden ya da
/// "Instagram'dan ekle" ekranından gelir.
class SharePayload {
  const SharePayload({this.url, this.caption, this.imageBytes, this.imageMime});

  final String? url;
  final String? caption;
  final Uint8List? imageBytes;

  /// `image/jpeg`, `image/png`, `image/webp` ya da `image/gif`.
  final String? imageMime;

  bool get hasImage => imageBytes != null && imageMime != null;
  bool get isEmpty =>
      (url == null || url!.isEmpty) &&
      (caption == null || caption!.trim().isEmpty) &&
      !hasImage;

  /// Paylaşım menüsünden gelen metin: ilk web bağlantısı [url], kalan metin
  /// (Instagram genelde yalnızca bağlantı gönderir) [caption] olur.
  factory SharePayload.fromSharedText(String text) {
    final match = _urlPattern.firstMatch(text);
    final url = match?.group(0);
    final rest =
        (match == null ? text : text.replaceRange(match.start, match.end, ''))
            .trim();
    return SharePayload(url: url, caption: rest.isEmpty ? null : rest);
  }

  SharePayload copyWith({
    String? url,
    String? caption,
    Uint8List? imageBytes,
    String? imageMime,
    bool clearImage = false,
  }) => SharePayload(
    url: url ?? this.url,
    caption: caption ?? this.caption,
    imageBytes: clearImage ? null : imageBytes ?? this.imageBytes,
    imageMime: clearImage ? null : imageMime ?? this.imageMime,
  );

  /// `ingest-share` gövdesi.
  Map<String, dynamic> toBody() => {
    if (url case final u? when u.isNotEmpty) 'url': u,
    if (caption case final c? when c.trim().isNotEmpty) 'caption': c.trim(),
    if (hasImage)
      'image': {'media_type': imageMime, 'data': base64Encode(imageBytes!)},
  };

  static final _urlPattern = RegExp(
    r'''https?://[^\s<>"']+''',
    caseSensitive: false,
  );
}

/// Claude'un 5 MB görsel sınırı.
const maxShareImageBytes = 5 * 1024 * 1024;

/// Dosyanın ilk baytlarından desteklenen görsel türü; desteklenmiyorsa null.
/// (Paylaşım ve galeri her zaman MIME türü vermez; HEIC desteklenmez.)
String? sniffImageMime(Uint8List b) {
  bool at(int i, List<int> sig) {
    if (b.length < i + sig.length) return false;
    for (var k = 0; k < sig.length; k++) {
      if (b[i + k] != sig[k]) return false;
    }
    return true;
  }

  if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  return null;
}

/// Taslaktaki mekânın nasıl bulunduğu.
enum VenueMatch {
  /// Kayıtlı mekân; formda seçili gelir.
  known,

  /// Mapbox önerisi; formda "Yeni mekân" olarak işaretli gelir, kullanıcı
  /// konumu kontrol eder.
  geocoded,

  /// Konum bulunamadı; kullanıcı arar ya da haritada işaretler.
  none;

  static VenueMatch parse(Object? v) => switch (v) {
    'known' => known,
    'geocoded' => geocoded,
    _ => none,
  };
}

/// Gönderide etkinliğin şehrinin nasıl geçtiği.
enum ShareCity {
  /// İzmir (ya da bir ilçesi) yazıyor; İzmir'i de içeren bir şehir listesi de
  /// buna girer.
  izmir,

  /// Hiç şehir yazmıyor; formda "İzmir'de mi, emin misin?" diye sorulur.
  unstated,

  /// Açıkça başka bir şehir yazıyor; form açılmaz, "İzmir'de değil" uyarısı
  /// çıkar.
  elsewhere;

  /// `city` alanı; onu göndermeyen eski sunucuda `in_izmir`den türetilir.
  static ShareCity parse(Map<String, dynamic> draft) => switch (draft['city']) {
    'izmir' => izmir,
    'unstated' => unstated,
    'elsewhere' => elsewhere,
    _ => draft['in_izmir'] == false ? elsewhere : izmir,
  };
}

/// Onay formunu önceden dolduran taslak. Alanlar `ingest-share` yanıtından
/// gelir; her biri boş olabilir, kullanıcı formda tamamlar.
class EventPrefill {
  const EventPrefill({
    this.title,
    this.description,
    this.category,
    this.startsAt,
    this.endsAt,
    this.venueId,
    this.venueName,
    this.venueAddress,
    this.lat,
    this.lng,
    this.venueMatch = VenueMatch.none,
    this.isFree = false,
    this.priceMin,
    this.priceMax,
    this.ticketUrl,
    this.requiresRegistration = false,
    this.city = ShareCity.izmir,
  });

  final String? title;
  final String? description;
  final String? category;

  /// UTC.
  final DateTime? startsAt;
  final DateTime? endsAt;

  final String? venueId;
  final String? venueName;
  final String? venueAddress;
  final double? lat;
  final double? lng;
  final VenueMatch venueMatch;

  final bool isFree;
  final double? priceMin;
  final double? priceMax;
  final String? ticketUrl;
  final bool requiresRegistration;
  final ShareCity city;

  VenueOption? get knownVenue => venueId == null || venueName == null
      ? null
      : VenueOption(id: venueId!, name: venueName!, address: venueAddress);

  factory EventPrefill.fromResponse(
    Map<String, dynamic> draft,
    Map<String, dynamic>? venue,
  ) {
    double? num_(Object? v) => v is num ? v.toDouble() : null;
    DateTime? date(Object? v) =>
        v is String ? DateTime.tryParse(v)?.toUtc() : null;
    final match = VenueMatch.parse(venue?['match']);
    return EventPrefill(
      title: draft['title'] as String?,
      description: draft['description'] as String?,
      category: draft['category'] as String?,
      startsAt: date(draft['starts_at']),
      endsAt: date(draft['ends_at']),
      venueId: match == VenueMatch.known ? (venue?['id'] as String?) : null,
      venueName:
          (venue?['name'] as String?) ?? (draft['venue_name'] as String?),
      venueAddress:
          (venue?['address'] as String?) ?? (draft['address'] as String?),
      lat: num_(venue?['lat']),
      lng: num_(venue?['lng']),
      venueMatch: match,
      isFree: draft['is_free'] == true,
      priceMin: num_(draft['price_min']),
      priceMax: num_(draft['price_max']),
      ticketUrl: draft['ticket_url'] as String?,
      requiresRegistration: draft['requires_registration'] == true,
      city: ShareCity.parse(draft),
    );
  }
}

/// `ingest-share` sonucu.
class ShareReadResult {
  const ShareReadResult({required this.isEvent, this.prefill, this.sourceUrl});

  /// Gönderide etkinlik bulunamadıysa false; kullanıcı yine de formu
  /// kendisi doldurabilir.
  final bool isEvent;
  final EventPrefill? prefill;

  /// İzleme parametreleri atılmış gönderi bağlantısı.
  final String? sourceUrl;

  factory ShareReadResult.fromJson(Map<String, dynamic> j) {
    final draft = j['draft'] as Map<String, dynamic>?;
    return ShareReadResult(
      isEvent: j['is_event'] == true && draft != null,
      prefill: draft == null
          ? null
          : EventPrefill.fromResponse(
              draft,
              j['venue'] as Map<String, dynamic>?,
            ),
      sourceUrl: j['source_url'] as String?,
    );
  }
}

/// Onay formunu paylaşım modunda açan bağlam.
class ShareContext {
  const ShareContext({this.sourceUrl, this.prefill});
  final String? sourceUrl;
  final EventPrefill? prefill;
}

/// `submit_shared_event` parametreleri: organizatör formuyla aynı alanlar ve
/// kaynak bağlantısı.
Map<String, dynamic> sharedEventParams(EventDraft draft, String? sourceUrl) => {
  'p_source_url': sourceUrl,
  ...draft.toParams(),
};
