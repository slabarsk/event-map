import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../data/share_repository.dart';
import '../domain/share_models.dart';

/// main.dart içinde Supabase repository ile override edilir; varsayılan bellek
/// içi demo (testler bunu kullanır).
final shareRepositoryProvider = Provider<ShareRepository>(
  (ref) => DemoShareRepository(),
);

/// Paylaşım menüsünden gelen ve henüz ekranda açılmamış gönderi. Uygulama
/// kapalıyken paylaşılırsa giriş/onboarding bitene kadar burada bekler.
final incomingShareProvider = NotifierProvider<IncomingShare, SharePayload?>(
  IncomingShare.new,
);

class IncomingShare extends Notifier<SharePayload?> {
  @override
  SharePayload? build() => null;

  void set(SharePayload payload) => state = payload;

  /// Ekran gönderiyi aldı; bir daha açılmasın.
  SharePayload? take() {
    final p = state;
    state = null;
    return p;
  }
}

/// Android paylaşım menüsü (Instagram → Paylaş → Event Map). Metin (gönderi
/// bağlantısı) ve görsel (afiş / ekran görüntüsü) kabul edilir. Web'de ve
/// masaüstünde yoktur; orada "Instagram'dan ekle" ekranı kullanılır.
class ShareIntentListener {
  ShareIntentListener(this._onShare);
  final void Function(SharePayload payload) _onShare;
  StreamSubscription<List<SharedMediaFile>>? _sub;

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<void> start() async {
    if (!supported) return;
    final intents = ReceiveSharingIntent.instance;
    _sub = intents.getMediaStream().listen(
      _handle,
      onError: (Object e) => debugPrint('paylaşım alınamadı: $e'),
    );
    try {
      final initial = await intents.getInitialMedia();
      await _handle(initial);
      await intents.reset();
    } on Exception catch (e) {
      debugPrint('ilk paylaşım alınamadı: $e');
    }
  }

  Future<void> _handle(List<SharedMediaFile> files) async {
    final payload = await payloadFromShared(files);
    if (payload != null && !payload.isEmpty) _onShare(payload);
  }

  void dispose() => _sub?.cancel();
}

/// Paylaşılan dosyalardan gönderi: ilk metin/bağlantı ve ilk desteklenen
/// görsel. Desteklenmeyen ya da 5 MB'tan büyük görsel atlanır; ekran yeni
/// görsel seçtirir.
@visibleForTesting
Future<SharePayload?> payloadFromShared(
  List<SharedMediaFile> files, {
  Future<Uint8List> Function(String path)? readBytes,
}) async {
  if (files.isEmpty) return null;
  final read = readBytes ?? (p) => File(p).readAsBytes();
  var payload = const SharePayload();
  for (final f in files) {
    switch (f.type) {
      case SharedMediaType.text || SharedMediaType.url:
        if (payload.url == null && payload.caption == null) {
          final text = SharePayload.fromSharedText(f.path);
          payload = payload.copyWith(url: text.url, caption: text.caption);
        }
      case SharedMediaType.image:
        if (payload.hasImage) continue;
        try {
          final bytes = await read(f.path);
          final mime = sniffImageMime(bytes);
          if (mime != null && bytes.length <= maxShareImageBytes) {
            payload = payload.copyWith(imageBytes: bytes, imageMime: mime);
          }
        } on Exception catch (e) {
          debugPrint('paylaşılan görsel okunamadı: $e');
        }
        // iOS'ta paylaşım eklentisi gönderi metnini ayrıca verir.
        if (f.message case final m? when payload.url == null) {
          final text = SharePayload.fromSharedText(m);
          payload = payload.copyWith(url: text.url, caption: text.caption);
        }
      case SharedMediaType.video || SharedMediaType.file:
        break;
    }
  }
  return payload;
}
