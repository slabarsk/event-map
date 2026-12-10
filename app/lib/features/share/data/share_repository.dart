import 'package:supabase_flutter/supabase_flutter.dart';

import '../../organizer/domain/organizer_event.dart';
import '../domain/share_models.dart';

/// Ekranda doğrudan gösterilebilen, Türkçe mesajlı paylaşım hatası.
class ShareFailure implements Exception {
  const ShareFailure(this.message, {this.canFillManually = false});
  final String message;

  /// Taslak çıkarılamadı ama kullanıcı formu kendisi doldurabilir
  /// (Claude'a ulaşılamadı gibi).
  final bool canFillManually;

  @override
  String toString() => message;
}

/// Instagram paylaşımı → pin akışı: gönderiden taslak okuma ve onaylanan
/// etkinliği gönderme.
abstract class ShareRepository {
  /// `ingest-share`: görsel ve/veya açıklamadan etkinlik taslağı. Hiçbir şey
  /// kaydedilmez.
  Future<ShareReadResult> read(SharePayload payload);

  /// `submit_shared_event`: etkinlik pending olarak yazılır; paylaşan hemen,
  /// herkes admin onayından sonra görür. Etkinlik kimliğini döndürür.
  Future<String> submit(EventDraft draft, {String? sourceUrl});

  /// false ise [read] gönderiyi okumaz, sabit bir örnek taslak döndürür
  /// (demo modu). Ekran bunu kullanıcıya söyler.
  bool get readsPosts;
}

class SupabaseShareRepository implements ShareRepository {
  SupabaseShareRepository(this._client);
  final SupabaseClient _client;

  @override
  bool get readsPosts => true;

  @override
  Future<ShareReadResult> read(SharePayload payload) async {
    try {
      final res = await _client.functions.invoke(
        'ingest-share',
        body: payload.toBody(),
      );
      return ShareReadResult.fromJson(res.data as Map<String, dynamic>);
    } on FunctionException catch (e) {
      final error = e.details is Map ? (e.details as Map)['error'] : null;
      throw switch ((e.status, error)) {
        (422, _) => const ShareFailure(
          'Instagram bağlantısından bilgileri okuyamıyoruz. '
          'Gönderinin ekran görüntüsünü ekle ya da açıklamasını yapıştır.',
        ),
        (400, 'invalid_image') => const ShareFailure(
          'Bu görsel okunamadı. JPEG ya da PNG bir ekran görüntüsü dene.',
        ),
        (400, _) => const ShareFailure('Açıklama çok uzun; kısaltıp dene.'),
        (401, _) => const ShareFailure(
          'Oturumun sona ermiş, yeniden giriş yap.',
        ),
        (404, _) => const ShareFailure(
          'Paylaşım servisi henüz yayında değil.',
          canFillManually: true,
        ),
        _ => const ShareFailure(
          'Gönderi şu an okunamadı.',
          canFillManually: true,
        ),
      };
    } on Exception {
      throw const ShareFailure(
        'Bağlantı kurulamadı, tekrar dene.',
        canFillManually: true,
      );
    }
  }

  @override
  Future<String> submit(EventDraft draft, {String? sourceUrl}) async {
    try {
      return await _client.rpc<String>(
        'submit_shared_event',
        params: sharedEventParams(draft, sourceUrl),
      );
    } on PostgrestException catch (e) {
      throw ShareFailure(switch (e.code) {
        '42501' => 'Paylaşmak için giriş yapmalısın.',
        '54000' => 'Bugün için paylaşım sınırına ulaştın, yarın tekrar dene.',
        '22023' => _validationMessage(e.message),
        '23514' => 'Bilgilerden biri geçersiz (fiyat aralığı ya da saatler).',
        _ => 'Sunucu hatası, tekrar dene.',
      });
    } on AuthException {
      throw const ShareFailure('Oturumun sona ermiş, yeniden giriş yap.');
    }
  }

  static String _validationMessage(String m) {
    if (m.contains('future')) return 'Başlangıç saati gelecekte olmalı.';
    if (m.contains('outside')) {
      return 'Mekân konumu İzmir/Türkiye dışında görünüyor.';
    }
    if (m.contains('source url')) return 'Gönderi bağlantısı geçersiz.';
    if (m.contains('venue')) return 'Mekân seç ya da haritadan konum işaretle.';
    return 'Eksik ya da geçersiz bilgi var.';
  }
}

/// Supabase olmadan (demo modu ve testler): her gönderiden aynı örnek taslak
/// çıkar, gönderilenler bellekte tutulur.
class DemoShareRepository implements ShareRepository {
  DemoShareRepository({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  final List<(EventDraft, String?)> submitted = [];

  @override
  bool get readsPosts => false;

  @override
  Future<ShareReadResult> read(SharePayload payload) async {
    if (!payload.hasImage && (payload.caption?.trim().length ?? 0) < 15) {
      throw const ShareFailure(
        'Instagram bağlantısından bilgileri okuyamıyoruz. '
        'Gönderinin ekran görüntüsünü ekle ya da açıklamasını yapıştır.',
      );
    }
    final now = _clock().toUtc();
    // Yarın 21:00 İzmir (UTC+3).
    final start = DateTime.utc(now.year, now.month, now.day + 1, 18);
    return ShareReadResult(
      isEvent: true,
      sourceUrl: payload.url,
      prefill: EventPrefill(
        title: 'Kordon Akustik Gece',
        description: 'Yerel gruplardan akustik performanslar.',
        category: 'concert',
        startsAt: start,
        venueId: 'venue-kulturpark',
        venueName: 'Kültürpark Açık Hava Tiyatrosu',
        venueAddress: 'Konak/İzmir',
        venueMatch: VenueMatch.known,
        priceMin: 250,
        priceMax: 250,
      ),
    );
  }

  @override
  Future<String> submit(EventDraft draft, {String? sourceUrl}) async {
    submitted.add((draft, sourceUrl));
    return 'demo-share-${submitted.length}';
  }
}
