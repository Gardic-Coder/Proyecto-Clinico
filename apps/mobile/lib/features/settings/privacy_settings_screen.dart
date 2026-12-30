import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../security/device_hardening.dart';

/// Pantalla de transparencia local-first y controles granulares de privacidad.
///
/// Detalla qué información permanece cifrada exclusivamente en el teléfono,
/// qué datos mínimos se envían al servidor para autenticación y permite activar
/// o desactivar los dos interruptores opt-in de telemetría PII-free (ADR 0007).
class PrivacySettingsScreen extends StatelessWidget {
  const PrivacySettingsScreen({super.key});

  Future<void> _copyPrivacyUrl(BuildContext context, String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Enlace de política de privacidad copiado.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final privacy = PrivacySettingsScope.maybeOf(context);
    final hardening = DeviceHardeningScope.maybeOf(context);
    final privacyUrl = '${session.serverUrl}/privacy';
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Privacidad y datos')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: AppSpacing.contentMaxWidth,
          ),
          child: ListView(
            padding: AppSpacing.screenPadding,
            children: [
              const AppInlineBanner(
                tone: AppBannerTone.success,
                title: 'Modelo local-first estricto',
                message:
                    'Tus notas, plantillas y cálculos clínicos nunca se suben '
                    'al servidor. Permanecen cifrados únicamente en este '
                    'dispositivo.',
              ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Qué se guarda en este dispositivo'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.enhanced_encryption_outlined,
                        color: semantic.success,
                      ),
                      title: const Text('Base de datos clínica cifrada'),
                      subtitle: const Text(
                        'Notas, valores clínicos, plantillas, calculadoras e '
                        'índice de búsqueda cifrados con SQLCipher v4 (AES-256).',
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.key_outlined),
                      title: Text('Claves en Android Keystore'),
                      subtitle: Text(
                        'La clave de cifrado y los tokens de sesión se '
                        'custodian en el almacén seguro del hardware.',
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: Icon(Icons.cloud_off_outlined),
                      title: Text('Sin copias en la nube del sistema'),
                      subtitle: Text(
                        'Las copias automáticas de Android y transferencias '
                        'entre dispositivos están bloqueadas (allowBackup=false).',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Qué se envía al servidor'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: Icon(Icons.verified_user_outlined,
                          color: scheme.primary),
                      title: const Text('Solo cuenta y sesión (HTTPS/TLS)'),
                      subtitle: const Text(
                        'Correo de acceso, verificación de sesión y gestión '
                        'de contraseña. Sin nombres de pacientes ni notas.',
                      ),
                    ),
                  ],
                ),
              ),
              if (hardening != null) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                const AppSectionHeader(
                  title: 'Protección del dispositivo (SEC-17)',
                ),
                if (hardening.isDeviceCompromised) ...[
                  const AppInlineBanner(
                    tone: AppBannerTone.warning,
                    title: 'Dispositivo con señales de root o modificación',
                    message:
                        'Se ha activado la degradación segura: bloqueo de '
                        'capturas y cortina en segundo plano obligatorios. '
                        'Evita almacenar información sensible sin cifrado.',
                  ),
                  const SizedBox(height: AppSpacing.sm),
                ],
                AppSectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('sec17_flag_secure_switch'),
                        value: hardening.screenProtectionEnabled,
                        onChanged: hardening.isDeviceCompromised ||
                                !hardening.integrity.supportsFlagSecure
                            ? null
                            : hardening.setScreenProtectionEnabled,
                        title: const Text('Bloquear capturas en notas clínicas'),
                        subtitle: Text(
                          hardening.integrity.supportsFlagSecure
                              ? 'Aplica FLAG_SECURE en Android para evitar '
                                  'capturas y miniaturas en recientes.'
                              : 'No disponible en navegador/PWA; usa bloqueo '
                                  'del dispositivo y cierre de sesión.',
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('sec17_privacy_curtain_switch'),
                        value: hardening.privacyCurtainEnabled,
                        onChanged: hardening.isDeviceCompromised
                            ? null
                            : hardening.setPrivacyCurtainEnabled,
                        title: const Text('Cortina en segundo plano'),
                        subtitle: const Text(
                          'Oculta el contenido clínico al cambiar de app.',
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('sec17_inactivity_lock_switch'),
                        value: hardening.inactivityLockEnabled,
                        onChanged: hardening.setInactivityLockEnabled,
                        title: const Text('Bloqueo por inactividad'),
                        subtitle: Text(
                          'Bloquea tras ${hardening.inactivityTimeout.inMinutes} min sin actividad.',
                        ),
                      ),
                      if (hardening.inactivityLockEnabled) ...[
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.xs,
                            AppSpacing.md,
                            AppSpacing.sm,
                          ),
                          child: Wrap(
                            spacing: AppSpacing.xs,
                            children: [
                              for (final duration
                                  in DeviceHardeningController.allowedTimeouts)
                                ChoiceChip(
                                  label: Text('${duration.inMinutes} min'),
                                  selected:
                                      hardening.inactivityTimeout == duration,
                                  onSelected: (_) =>
                                      hardening.setInactivityTimeout(duration),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (privacy != null) ...[
                const SizedBox(height: AppSpacing.sectionGap),
                const AppSectionHeader(
                  title: 'IA de servidor y media transitoria (opt-in)',
                  subtitle:
                      'Desactivado por defecto y revocable en cualquier momento. El texto pasa por seudonimización local antes de enviarse a TEE/ZDR.',
                ),
                AppSectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('privacy_server_ai_text_switch'),
                        value: privacy.serverAiTextConsent,
                        onChanged: privacy.setServerAiTextConsent,
                        title: const Text('IA de servidor (texto seudonimizado)'),
                        subtitle: const Text(
                          'Plan Plus: procesa texto con tokens PII reemplazados '
                          'en cliente, sin enviar ni persistir el mapping.',
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        key: const ValueKey('privacy_server_ai_media_switch'),
                        value: privacy.serverAiMediaConsent,
                        onChanged: privacy.setServerAiMediaConsent,
                        title: const Text('Media transitoria (audio/imagen OCR/ASR)'),
                        subtitle: const Text(
                          'Solo cuando se requiere OCR/ASR en servidor (p. ej. PWA). '
                          'TTL corto (≤ 15 min) y borrado tras procesar.',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.sectionGap),
                const AppSectionHeader(
                  title: 'Telemetría opcional (sin datos clínicos)',
                  subtitle:
                      'Activada durante la beta para medir preferencias de UI; puedes desactivarla cuando quieras. Nunca incluye textos ni datos de pacientes.',
                ),
                AppSectionCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SwitchListTile(
                        value: privacy.analyticsOptIn,
                        onChanged: privacy.setAnalyticsOptIn,
                        title: const Text('Métricas anónimas de uso'),
                        subtitle: const Text(
                          'Ayuda a mejorar pantallas y flujos sin enviar '
                          'títulos, notas ni valores médicos.',
                        ),
                      ),
                      const Divider(),
                      SwitchListTile(
                        value: privacy.crashReportsOptIn,
                        onChanged: privacy.setCrashReportsOptIn,
                        title: const Text('Reportes técnicos de errores'),
                        subtitle: const Text(
                          'Envía código interno y traza técnica sanitizada '
                          'para corregir fallos sin mensajes ni datos clínicos.',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Guía local-first y gestión de datos'),
              AppSectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      key: const ValueKey('privacy_open_onboarding_tile'),
                      leading: const Icon(Icons.school_outlined),
                      title: const Text('Ver guía de privacidad y planes (3 pasos)'),
                      subtitle: const Text(
                        'Light, Plus, Offline Plus, nube ZK y frase de recuperación.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context)
                          .pushNamed(AppRoutes.privacyOnboarding),
                    ),
                    const Divider(),
                    ListTile(
                      key: const ValueKey('privacy_open_storage_tile'),
                      leading: const Icon(Icons.storage_outlined),
                      title: const Text('Gestionar almacenamiento y backup .mnx'),
                      subtitle: const Text(
                        'Exportar/restaurar backup cifrado o borrar datos locales.',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context)
                          .pushNamed(AppRoutes.storageSettings),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.sectionGap),
              const AppSectionHeader(title: 'Política pública'),
              AppSectionCard(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  children: [
                    Icon(
                      Icons.policy_outlined,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Política de privacidad',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            privacyUrl,
                            style: theme.textTheme.bodySmall,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    OutlinedButton.icon(
                      onPressed: () => _copyPrivacyUrl(context, privacyUrl),
                      icon: const Icon(Icons.copy_outlined, size: 16),
                      label: const Text('Copiar enlace'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
