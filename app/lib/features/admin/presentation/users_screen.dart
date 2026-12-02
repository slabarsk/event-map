import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/common.dart';
import '../application/admin_providers.dart';
import '../domain/admin_user.dart';
import 'widgets/admin_widgets.dart';

/// Kayıtlı normal kullanıcılar: ad / e-posta araması + tablo (dar ekranda kart
/// listesi). Yalnızca okunur; tercihler ve konum bu ekrana hiç gelmez.
class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});

  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final users = ref.watch(adminUsersProvider);
    final text = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
      children: [
        MaxWidth(
          width: 1000,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const DisplayTitle('Kayıtlı', accent: 'kullanıcılar'),
              const SizedBox(height: 8),
              Text(
                'Uygulamaya kayıt olan kullanıcılar. Yalnızca ad, e-posta, '
                'kayıt tarihi ve kurulum durumu gösterilir; tercihler ve '
                'konum panele açılmaz.',
                style: text.bodyMedium,
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('users-search'),
                      controller: _search,
                      onChanged: (v) => setState(() => _query = v),
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        hintText: 'Ad ya da e-posta ara',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GlassIconButton(
                    tooltip: 'Yenile',
                    icon: Icons.refresh_rounded,
                    onPressed: () => ref.invalidate(adminUsersProvider),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              users.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => AdminMessage(
                  icon: Icons.cloud_off_rounded,
                  title: 'Kullanıcılar yüklenemedi',
                  body: '$e',
                  onRetry: () => ref.invalidate(adminUsersProvider),
                ),
                data: (data) => _content(data, text),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _content(AdminUsers data, TextTheme text) {
    if (data.items.isEmpty) {
      return const AdminMessage(
        icon: Icons.group_off_rounded,
        title: 'Henüz kayıtlı kullanıcı yok',
      );
    }
    final shown = data.items.where((u) => u.matches(_query)).toList();
    final summary = _query.trim().isNotEmpty
        ? '${shown.length} eşleşme'
        : data.truncated
        ? 'Toplam ${data.total} kullanıcı, en yeni ${data.items.length} '
              'tanesi gösteriliyor'
        : '${data.total} kullanıcı';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Text(summary, style: text.labelLarge),
        ),
        if (shown.isEmpty)
          const AdminMessage(
            icon: Icons.search_off_rounded,
            title: 'Aramayla eşleşen kullanıcı yok',
          )
        else
          _UsersTable(items: shown),
      ],
    );
  }
}

class _UsersTable extends StatelessWidget {
  const _UsersTable({required this.items});
  final List<AdminUser> items;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 720;
        return GlassCard(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              if (wide)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                  child: DefaultTextStyle(
                    style: text.labelSmall!.copyWith(
                      color: AppColors.inkSoft,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                    ),
                    child: const Row(
                      children: [
                        Expanded(flex: 4, child: Text('AD SOYAD')),
                        Expanded(flex: 5, child: Text('E-POSTA')),
                        Expanded(flex: 3, child: Text('KAYIT TARİHİ')),
                        SizedBox(width: 150, child: Text('KURULUM')),
                      ],
                    ),
                  ),
                ),
              for (final (i, item) in items.indexed) ...[
                if (i > 0 || wide) const Divider(indent: 20, endIndent: 20),
                _UserRow(item: item, wide: wide),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _UserRow extends StatelessWidget {
  const _UserRow({required this.item, required this.wide});
  final AdminUser item;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;

    final name = Row(
      children: [
        InitialsAvatar(item.displayName, size: 38),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            item.fullName.trim().isEmpty ? 'İsim girilmemiş' : item.fullName,
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    final email = Text(
      item.email,
      style: text.bodyMedium?.copyWith(color: AppColors.ink),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final date = Text(formatAdminDate(item.createdAt), style: text.bodyMedium);
    final chip = _OnboardingChip(done: item.onboardingCompleted);

    return Padding(
      key: ValueKey('user-${item.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: wide
          ? Row(
              children: [
                Expanded(flex: 4, child: name),
                Expanded(flex: 5, child: email),
                Expanded(flex: 3, child: date),
                SizedBox(
                  width: 150,
                  child: Align(alignment: Alignment.centerLeft, child: chip),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: name),
                    chip,
                  ],
                ),
                const SizedBox(height: 8),
                email,
                const SizedBox(height: 4),
                date,
              ],
            ),
    );
  }
}

/// Onboarding'i bitirmiş mi: tamamlayanlar yeşil, bekleyenler sarı.
class _OnboardingChip extends StatelessWidget {
  const _OnboardingChip({required this.done});
  final bool done;

  @override
  Widget build(BuildContext context) {
    final color = done ? AppColors.success : AppColors.amber;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            done ? Icons.check_circle_rounded : Icons.hourglass_top_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              done ? 'Tamamlandı' : 'Bekliyor',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}
