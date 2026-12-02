import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/router/app_router.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/aurora_background.dart';
import '../../../core/widgets/common.dart';
import '../../auth/application/auth_controller.dart';
import 'widgets/admin_widgets.dart';

enum _AdminSection { applications, events, users }

/// Admin panelinin iskeleti: geniş ekranda solda menü, dar ekranda üst çubuk.
class AdminShell extends ConsumerWidget {
  const AdminShell({super.key, required this.child, this.location = '/admin'});
  final Widget child;
  final String location;

  _AdminSection get _section => location.startsWith(Routes.adminEvents)
      ? _AdminSection.events
      : location.startsWith(Routes.adminUsers)
      ? _AdminSection.users
      : _AdminSection.applications;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).value;
    final name = user?.fullName.trim().isNotEmpty == true
        ? user!.fullName
        : (user?.email ?? 'Admin');

    Future<void> signOut() =>
        ref.read(authControllerProvider.notifier).signOut();

    return Scaffold(
      body: AuroraBackground(
        intensity: 0.6,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= adminWideBreakpoint;
              if (!wide) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          const BrandMark(size: 36),
                          const Spacer(),
                          GlassIconButton(
                            tooltip: 'Çıkış yap',
                            icon: Icons.logout_rounded,
                            onPressed: signOut,
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: Row(
                        children: [
                          // Üç menü telefon genişliğine sığmaz: yalnızca aktif
                          // olan etiketini gösterir, diğerleri simge olarak kalır.
                          for (final (i, s)
                              in _AdminSection.values.indexed) ...[
                            if (i > 0) const SizedBox(width: 8),
                            Expanded(
                              flex: s == _section ? 3 : 1,
                              child: _NavPill(
                                icon: s.icon,
                                label: s.shortLabel,
                                active: s == _section,
                                iconOnlyWhenInactive: true,
                                onTap: () => context.go(s.route),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    Expanded(child: child),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 20, 0, 20),
                    child: SizedBox(
                      width: 260,
                      child: _Sidebar(
                        name: name,
                        section: _section,
                        onSignOut: signOut,
                      ),
                    ),
                  ),
                  Expanded(child: child),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

extension on _AdminSection {
  IconData get icon => switch (this) {
    _AdminSection.applications => Icons.how_to_reg_rounded,
    _AdminSection.events => Icons.event_available_rounded,
    _AdminSection.users => Icons.group_rounded,
  };

  /// Yan menüdeki uzun ad.
  String get label => switch (this) {
    _AdminSection.applications => 'Organizatör başvuruları',
    _AdminSection.events => 'Etkinlik onayları',
    _AdminSection.users => 'Kullanıcılar',
  };

  /// Dar ekrandaki üst menüde kullanılan kısa ad.
  String get shortLabel => switch (this) {
    _AdminSection.applications => 'Başvurular',
    _AdminSection.events => 'Etkinlikler',
    _AdminSection.users => 'Kullanıcılar',
  };

  String get route => switch (this) {
    _AdminSection.applications => Routes.admin,
    _AdminSection.events => Routes.adminEvents,
    _AdminSection.users => Routes.adminUsers,
  };
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.name,
    required this.section,
    required this.onSignOut,
  });
  final String name;
  final _AdminSection section;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return GlassCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(fit: BoxFit.scaleDown, child: BrandMark(size: 40)),
          ),
          const SizedBox(height: 28),
          const SectionLabel('Yönetim'),
          for (final (i, s) in _AdminSection.values.indexed) ...[
            if (i > 0) const SizedBox(height: 6),
            _NavPill(
              icon: s.icon,
              label: s.label,
              active: s == section,
              onTap: () => context.go(s.route),
            ),
          ],
          const Spacer(),
          const Divider(),
          const SizedBox(height: 14),
          Row(
            children: [
              InitialsAvatar(name, size: 36),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelLarge,
                    ),
                    Text('Admin', style: text.bodySmall),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Çıkış yap',
                onPressed: onSignOut,
                icon: const Icon(
                  Icons.logout_rounded,
                  color: AppColors.inkSoft,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NavPill extends StatelessWidget {
  const _NavPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.iconOnlyWhenInactive = false,
  });
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  /// Dar ekranda yalnızca aktif menü etiketini gösterir.
  final bool iconOnlyWhenInactive;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final color = active ? accent : AppColors.inkSoft;
    if (iconOnlyWhenInactive && !active) {
      return Tooltip(
        message: label,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Icon(icon, color: color, size: 20),
            ),
          ),
        ),
      );
    }
    return Material(
      color: active ? accent.withValues(alpha: 0.12) : Colors.transparent,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
