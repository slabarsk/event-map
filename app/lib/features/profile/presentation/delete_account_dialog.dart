import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/auth_repository.dart';

/// "Hesabımı sil" onayı. Silme diyalog açıkken yapılır: düğme beklerken
/// döner, hata diyalogda gösterilir ve kullanıcı tekrar deneyebilir.
///
/// Başarılı olunca oturum kapanır; router karşılama ekranına döner ve
/// hatırlatıcı bildirimleri `remindersProvider` cihazdan siler.
Future<void> showDeleteAccountDialog(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const DeleteAccountDialog(),
);

class DeleteAccountDialog extends ConsumerStatefulWidget {
  const DeleteAccountDialog({super.key});

  @override
  ConsumerState<DeleteAccountDialog> createState() =>
      _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends ConsumerState<DeleteAccountDialog> {
  bool _busy = false;
  String? _error;

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    // Başarıda yönlendirme diyaloğu ve profil ekranını kaldırabilir; bu
    // yüzden ikisi önceden alınır. Mesaj kök ScaffoldMessenger'da, karşılama
    // ekranında görünür.
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(authControllerProvider.notifier).deleteAccount();
    } on AuthFailure catch (e) {
      _fail(e.message);
      return;
    } catch (_) {
      _fail('Hesabın silinemedi, biraz sonra tekrar dene.');
      return;
    }
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Hesabın ve verilerin kalıcı olarak silindi.'),
          backgroundColor: AppColors.ink,
        ),
      );
    if (mounted) navigator.pop();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Hesabını silmek istiyor musun?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Profilin, tercihlerin, kayıtlı etkinliklerin ve '
              'hatırlatıcıların kalıcı olarak silinir. Organizatörsen onay '
              'bekleyen ve reddedilen etkinliklerin de silinir; yayındaki '
              'etkinlikler hesabınla bağı kaldırılarak haritada kalır. '
              'Bu işlem geri alınamaz.',
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                key: const ValueKey('delete-account-error'),
                style: const TextStyle(
                  color: AppColors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: const Text('Vazgeç'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.error,
              minimumSize: const Size(0, 44),
            ),
            onPressed: _busy ? null : _delete,
            child: _busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                      semanticsLabel: 'Hesap siliniyor',
                    ),
                  )
                : Text(_error == null ? 'Kalıcı olarak sil' : 'Tekrar dene'),
          ),
        ],
      ),
    );
  }
}
