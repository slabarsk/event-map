import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/domain/app_user.dart';
import '../../auth/presentation/widgets/auth_widgets.dart';
import '../../organizer/presentation/submit_event_screen.dart';
import '../application/share_providers.dart';
import '../data/share_repository.dart';
import '../domain/share_models.dart';

/// Instagram'dan ekle: gönderinin bağlantısı, afiş / ekran görüntüsü ve
/// isteğe bağlı açıklama. "Bilgileri oku" ile Claude taslak çıkarır ve onay
/// formu dolu açılır. Paylaşım menüsünden gelen gönderi alanları doldurur.
///
/// Instagram bağlantısı sunucudan okunmaz (scraping yok); bu yüzden görsel ya
/// da açıklama gerekir. Görsel yalnızca okuma isteğinde kullanılır, saklanmaz.
class ShareScreen extends ConsumerStatefulWidget {
  const ShareScreen({
    super.key,
    this.initial,
    this.pickImage,
    this.showTiles = true,
  });

  /// Testlerde paylaşılan gönderi; normalde paylaşım menüsünden gelir.
  final SharePayload? initial;

  /// Testlerde galeri yerine.
  final Future<Uint8List?> Function()? pickImage;

  /// Onay formundaki harita karoları (testlerde kapalı).
  final bool showTiles;

  @override
  ConsumerState<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends ConsumerState<ShareScreen> {
  final _url = TextEditingController();
  final _caption = TextEditingController();
  Uint8List? _image;
  String? _imageMime;
  bool _reading = false;

  @override
  void initState() {
    super.initState();
    if (widget.initial case final p?) _apply(p);
    // Paylaşım menüsünden gelen gönderi: build sırasında provider değişmesin.
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeIncoming());
  }

  @override
  void dispose() {
    _url.dispose();
    _caption.dispose();
    super.dispose();
  }

  void _takeIncoming() {
    if (!mounted) return;
    final p = ref.read(incomingShareProvider.notifier).take();
    if (p != null) setState(() => _apply(p));
  }

  void _apply(SharePayload p) {
    if (p.url != null) _url.text = p.url!;
    if (p.caption != null) _caption.text = p.caption!;
    if (p.hasImage) {
      _image = p.imageBytes;
      _imageMime = p.imageMime;
    }
  }

  SharePayload get _payload => SharePayload(
    url: _url.text.trim().isEmpty ? null : _url.text.trim(),
    caption: _caption.text.trim().isEmpty ? null : _caption.text.trim(),
    imageBytes: _image,
    imageMime: _imageMime,
  );

  Future<Uint8List?> _pickFromGallery() async {
    // Büyük ekran görüntüleri küçültülüp JPEG'e çevrilir (5 MB sınırı).
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 2400,
      imageQuality: 85,
    );
    return file?.readAsBytes();
  }

  Future<void> _pick() async {
    final Uint8List? bytes;
    try {
      bytes = await (widget.pickImage ?? _pickFromGallery)();
    } on Exception {
      if (mounted) showMessage(context, 'Görsel açılamadı.', error: true);
      return;
    }
    if (bytes == null || !mounted) return;
    final mime = sniffImageMime(bytes);
    if (mime == null) {
      showMessage(context, 'JPEG ya da PNG bir görsel seç.', error: true);
      return;
    }
    if (bytes.length > maxShareImageBytes) {
      showMessage(context, 'Görsel 5 MB\'tan büyük.', error: true);
      return;
    }
    setState(() {
      _image = bytes;
      _imageMime = mime;
    });
  }

  Future<void> _read() async {
    final payload = _payload;
    if (!payload.hasImage && (payload.caption?.length ?? 0) < 15) {
      showMessage(
        context,
        'Instagram bağlantısından bilgileri okuyamıyoruz. Gönderinin ekran '
        'görüntüsünü ekle ya da açıklamasını yapıştır.',
        error: true,
      );
      return;
    }
    setState(() => _reading = true);
    try {
      final result = await ref.read(shareRepositoryProvider).read(payload);
      if (!mounted) return;
      if (!result.isEvent) {
        showMessage(
          context,
          'Bu gönderide bir etkinlik bulamadık. İstersen bilgileri kendin gir.',
          error: true,
        );
        return;
      }
      if (result.prefill?.city == ShareCity.elsewhere) {
        _showOutsideIzmir();
        return;
      }
      _openForm(
        ShareContext(
          sourceUrl: result.sourceUrl ?? payload.url,
          prefill: result.prefill,
        ),
      );
    } on ShareFailure catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  void _reset() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _url.clear();
      _caption.clear();
      _image = null;
      _imageMime = null;
    });
  }

  /// Gönderide açıkça başka bir şehir yazıyor: onay formu açılmaz, "Tamam"
  /// alanları boşaltılmış bu ekrana döndürür. Alanlar kart açılırken silinir;
  /// kart açıkken gelen yeni bir paylaşım kaybolmasın.
  void _showOutsideIzmir() {
    _reset();
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const ValueKey('share-outside-izmir'),
        icon: const Icon(Icons.wrong_location_rounded, color: AppColors.error),
        title: const Text("Bu etkinlik İzmir'de değil"),
        content: const Text(
          "Lütfen İzmir'de olan etkinliklerden ekleyiniz.",
          textAlign: TextAlign.center,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }

  void _openForm(ShareContext share) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SubmitEventScreen(share: share, showTiles: widget.showTiles),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Ekran açıkken yeni bir paylaşım gelirse alanları ona göre doldur.
    ref.listen(incomingShareProvider, (_, next) {
      if (next != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _takeIncoming());
      }
    });
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Geri',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(Routes.home),
        ),
        title: Text(trUpper("Instagram'dan ekle")),
      ),
      body: AuroraBackground(
        colors: AppColors.blobsFor(UserRole.user),
        intensity: 0.6,
        child: SafeArea(
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                MaxWidth(
                  width: 560,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        "Instagram'da gördüğün etkinliği haritaya ekle. "
                        'Afişin ya da gönderinin ekran görüntüsünü ekle; '
                        'bilgileri biz okuyalım, sen kontrol et.',
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 20),
                      const SectionLabel('Afiş / ekran görüntüsü'),
                      _ImageSlot(
                        image: _image,
                        onPick: _pick,
                        onClear: () => setState(() {
                          _image = null;
                          _imageMime = null;
                        }),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Görsel yalnızca bilgileri okumak için kullanılır, '
                        'saklanmaz.',
                        style: text.bodySmall?.copyWith(
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 20),
                      const SectionLabel('Gönderi'),
                      TextField(
                        key: const ValueKey('share-url'),
                        controller: _url,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                          labelText: 'Instagram bağlantısı (isteğe bağlı)',
                          prefixIcon: Icon(Icons.link_rounded),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const ValueKey('share-caption'),
                        controller: _caption,
                        minLines: 3,
                        maxLines: 8,
                        maxLength: 2200,
                        decoration: const InputDecoration(
                          labelText: 'Gönderi açıklaması (isteğe bağlı)',
                          hintText: 'Açıklamayı kopyalayıp buraya yapıştır',
                          alignLabelWithHint: true,
                        ),
                      ),
                      if (!ref.watch(shareRepositoryProvider).readsPosts) ...[
                        const SizedBox(height: 12),
                        Text(
                          key: const ValueKey('share-demo-note'),
                          'Demo modu: gönderi okunmaz, her paylaşımda aynı '
                          'örnek taslak doldurulur. Gerçek okuma canlı '
                          'sürümde çalışır.',
                          style: text.bodySmall?.copyWith(
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      PrimaryButton(
                        label: 'Bilgileri oku',
                        icon: Icons.auto_awesome_rounded,
                        busy: _reading,
                        onPressed: _read,
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _reading
                            ? null
                            : () => _openForm(
                                ShareContext(sourceUrl: _payload.url),
                              ),
                        child: const Text('Bilgileri kendim gireceğim'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ImageSlot extends StatelessWidget {
  const _ImageSlot({
    required this.image,
    required this.onPick,
    required this.onClear,
  });
  final Uint8List? image;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final img = image;
    if (img == null) {
      return GlassCard(
        padding: EdgeInsets.zero,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: const ValueKey('share-pick-image'),
            borderRadius: BorderRadius.circular(24),
            onTap: onPick,
            child: const SizedBox(
              height: 140,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.add_photo_alternate_outlined, size: 36),
                  SizedBox(height: 8),
                  Text('Galeriden seç'),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Stack(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Image.memory(
            img,
            key: const ValueKey('share-image'),
            height: 260,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              height: 120,
              child: Center(child: Text('Önizleme yok')),
            ),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: IconButton.filledTonal(
            tooltip: 'Görseli kaldır',
            icon: const Icon(Icons.close_rounded),
            onPressed: onClear,
          ),
        ),
      ],
    );
  }
}
