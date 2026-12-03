import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import 'change_password_screen.dart';
import 'delete_account_screen.dart';

/// Pantalla de gestión de cuenta: perfil, seguridad, sesión y borrado.
class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  String? _formatDate(DateTime? date) {
    if (date == null) return null;
    final local = date.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    return '$day/$month/${local.year}';
  }

  void _openChangePassword(BuildContext context) {
    final navigator = Navigator.of(context);
    try {
      navigator.pushNamed(AppRoutes.changePassword);
    } catch (_) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const ChangePasswordScreen()),
      );
    }
  }

  void _openDeleteAccount(BuildContext context) {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    final navigator = Navigator.of(context);
    try {
      navigator.pushNamed(AppRoutes.deleteAccount);
    } catch (_) {
      navigator.push(
        MaterialPageRoute<void>(builder: (_) => const DeleteAccountScreen()),
      );
    }
  }

  Future<void> _logout(BuildContext context) async {
    final session = SessionScope.of(context);
    final navigation = NavigationScope.of(context);
    navigation.reset();
    await session.logout();
    if (context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final session = SessionScope.of(context);
    final user = session.user;
    final email = user?.email ?? session.email ?? 'Sin correo registrado';
    final hasPassword = user?.hasPassword ?? true;
    final createdLabel = _formatDate(user?.createdAt);

    return Scaffold(
      appBar: AppBar(title: const Text('Cuenta')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppSpacing.contentMaxWidth,
          ),
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: AppRadius.mdAll,
                      ),
                      child: Icon(
                        Icons.person_outline,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            email,
                            style: theme.textTheme.titleMedium,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hasPassword
                                ? 'Acceso con correo y contraseña'
                                : 'Acceso con proveedor externo',
                            style: theme.textTheme.bodySmall,
                          ),
                          if (createdLabel != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Miembro desde $createdLabel',
                              style: theme.textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Seguridad'),
              if (hasPassword)
                AppSectionCard(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    leading: const Icon(Icons.password_outlined),
                    title: const Text('Cambiar contraseña'),
                    subtitle: const Text(
                      'Actualiza tu contraseña y cierra sesiones en otros dispositivos.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _openChangePassword(context),
                  ),
                )
              else
                const AppInlineBanner(
                  tone: AppBannerTone.info,
                  message:
                      'Esta cuenta inicia sesión con un proveedor externo y no '
                      'utiliza contraseña local.',
                ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Sesión'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Cerrar sesión'),
                  subtitle: const Text(
                    'Cierra sesión en este dispositivo sin borrar tus notas locales.',
                  ),
                  onTap: () => _logout(context),
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Zona de peligro'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: Icon(
                    Icons.delete_forever_outlined,
                    color: scheme.error,
                  ),
                  title: Text(
                    'Eliminar cuenta',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Elimina permanentemente tu cuenta del servidor.',
                  ),
                  trailing: Icon(Icons.chevron_right, color: scheme.error),
                  onTap: () => _openDeleteAccount(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
