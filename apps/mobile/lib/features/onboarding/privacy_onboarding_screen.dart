import 'package:flutter/material.dart';

import '../../app/router/app_routes.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/platform_info.dart';
import '../../privacy/privacy_settings.dart';

/// Onboarding de 3 pasos sobre privacidad local-first, planes Light/Plus/
/// Offline Plus, nube Zero-Knowledge, frase de recuperación y consentimientos
/// separados para IA de servidor y media transitoria (#36).
class PrivacyOnboardingScreen extends StatefulWidget {
  const PrivacyOnboardingScreen({
    super.key,
    this.isWeb,
    this.privacySettings,
    this.onCompleted,
  });

  /// Permite forzar la variante PWA o nativa en tests sin consultar `kIsWeb`.
  final bool? isWeb;
  final PrivacySettings? privacySettings;
  final VoidCallback? onCompleted;

  @override
  State<PrivacyOnboardingScreen> createState() =>
      _PrivacyOnboardingScreenState();
}

class _PrivacyOnboardingScreenState extends State<PrivacyOnboardingScreen> {
  int _step = 0;
  bool _serverAiTextConsent = false;
  bool _serverAiMediaConsent = false;
  bool _acknowledgedIrreversibleLoss = false;
  bool _saving = false;

  bool get _isWeb => widget.isWeb ?? isWebPlatform;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final privacy = widget.privacySettings ?? PrivacySettingsScope.maybeOf(context);
    if (privacy != null && _step == 0 && !_saving) {
      _serverAiTextConsent = privacy.serverAiTextConsent;
      _serverAiMediaConsent = privacy.serverAiMediaConsent;
      _acknowledgedIrreversibleLoss = privacy.recoveryPhraseAcknowledged;
    }
  }

  Future<void> _finish() async {
    setState(() => _saving = true);
    try {
      final privacy =
          widget.privacySettings ?? PrivacySettingsScope.maybeOf(context);
      await privacy?.completeOnboarding(
        serverAiTextConsent: _serverAiTextConsent,
        serverAiMediaConsent: _serverAiMediaConsent,
        recoveryPhraseAcknowledged: _acknowledgedIrreversibleLoss,
      );
      if (!mounted) return;
      if (widget.onCompleted != null) {
        widget.onCompleted!();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text('Privacidad y tus datos (${_step + 1}/3)'),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppSpacing.contentMaxWidth,
            ),
            child: Column(
              children: [
                LinearProgressIndicator(value: (_step + 1) / 3),
                Expanded(
                  child: ListView(
                    padding: AppSpacing.screenPadding,
                    children: [
                      if (_step == 0) _buildStep1DataLocation(theme, scheme),
                      if (_step == 1) _buildStep2PlansAndAiConsent(theme, scheme),
                      if (_step == 2) _buildStep3RecoveryAndControl(theme, scheme),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    AppSpacing.xs,
                    AppSpacing.md,
                    AppSpacing.md,
                  ),
                  child: Row(
                    children: [
                      if (_step > 0) ...[
                        Expanded(
                          child: OutlinedButton(
                            key: const ValueKey('onboarding_back_button'),
                            onPressed: _saving
                                ? null
                                : () => setState(() => _step--),
                            child: const Text('Atrás'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                      ],
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          key: ValueKey(
                            _step < 2
                                ? 'onboarding_next_button'
                                : 'onboarding_finish_button',
                          ),
                          onPressed: _saving
                              ? null
                              : (_step < 2
                                  ? () => setState(() => _step++)
                                  : (_acknowledgedIrreversibleLoss
                                      ? _finish
                                      : null)),
                          child: Text(
                            _step < 2 ? 'Siguiente' : 'Entendido, comenzar',
                          ),
                        ),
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

  Widget _buildStep1DataLocation(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Dónde viven tus datos clínicos',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _isWeb
              ? 'En la versión web (PWA) la nube cifrada Zero-Knowledge es la '
                  'fuente de verdad porque el navegador puede expulsar el '
                  'almacenamiento local.'
              : 'MedNexo está diseñado bajo un modelo local-first cifrado: tus '
                  'historias, pacientes y notas residen cifrados en este '
                  'dispositivo y nunca se envían en claro al servidor.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        if (_isWeb) ...[
          const AppInlineBanner(
            tone: AppBannerTone.warning,
            title: 'Límites de la PWA en Safari iOS y navegadores',
            message:
                'Safari iOS puede borrar el almacenamiento local tras ~7 días '
                'de inactividad. La PWA requiere nube Zero-Knowledge obligatoria, '
                'usa caché descartable y no ejecuta IA local.',
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        AppSectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.enhanced_encryption_outlined),
                title: Text(
                  _isWeb
                      ? 'Nube cifrada Zero-Knowledge obligatoria'
                      : 'Base de datos local SQLCipher v4 (AES-256)',
                ),
                subtitle: Text(
                  _isWeb
                      ? 'Tus entidades se cifran en tu navegador con AES-256-GCM; '
                          'el servidor solo almacena blobs que no puede leer.'
                      : 'Notas, pacientes, fragmentos, plantillas e índice FTS5 '
                          'cifrados con clave de 256 bits en Keystore/Keychain.',
                ),
              ),
              const Divider(),
              const ListTile(
                leading: Icon(Icons.visibility_off_outlined),
                title: Text('Qué nunca sale sin cifrar del dispositivo'),
                subtitle: Text(
                  'Claves DEK/MK, frase de recuperación de 24 palabras, '
                  'mappings de identificación (PII) y notas en texto claro.',
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.sync_lock_outlined),
                title: const Text('Nube Zero-Knowledge y sincronización'),
                subtitle: Text(
                  _isWeb
                      ? 'Activa por defecto para evitar pérdida al limpiarse la caché.'
                      : 'Opcional (opt-in) en Android/iOS para sincronizar entre dispositivos.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStep2PlansAndAiConsent(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Niveles Light, Plus y Offline Plus',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Puedes usar MedNexo 100 % sin IA remota. La IA de servidor está '
          'desactivada por defecto y requiere tu consentimiento explícito.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const AppSectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.offline_bolt_outlined),
                title: Text('Light — 100 % offline'),
                subtitle: Text(
                  'Notas, plantillas, calculadoras y mapeo heurístico local sin '
                  'enviar datos clínicos a servidores.',
                ),
              ),
              Divider(),
              ListTile(
                leading: Icon(Icons.cloud_done_outlined),
                title: Text('Plus — IA de servidor con cuota (TEE + ZDR)'),
                subtitle: Text(
                  'Antes de enviar texto, el filtro local seudonimiza '
                  'identificadores (PII). El servidor opera en TEE con Zero '
                  'Data Retention y sin guardar el mapping.',
                ),
              ),
              Divider(),
              ListTile(
                leading: Icon(Icons.memory_outlined),
                title: Text('Offline Plus — DLC de pago único (solo nativo)'),
                subtitle: Text(
                  'Modelos locales ONNX, RAG clínico ligero y CIE-10 en el '
                  'dispositivo, sin dependencia de red ni cuotas remotas.',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const AppSectionHeader(
          title: 'Consentimientos opcionales y revocables',
          subtitle: 'Desactivados por defecto; puedes cambiarlos en Ajustes.',
        ),
        AppSectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                key: const ValueKey('onboarding_server_ai_text_switch'),
                value: _serverAiTextConsent,
                onChanged: (v) => setState(() => _serverAiTextConsent = v),
                title: const Text('Permitir IA de servidor (texto seudonimizado)'),
                subtitle: const Text(
                  'Envía texto con tokens PII reemplazados localmente hacia '
                  'proveedores TEE/ZDR. Nunca envía el mapping reversible.',
                ),
              ),
              const Divider(),
              SwitchListTile(
                key: const ValueKey('onboarding_server_ai_media_switch'),
                value: _serverAiMediaConsent,
                onChanged: (v) => setState(() => _serverAiMediaConsent = v),
                title: const Text('Permitir media transitoria (audio/imagen)'),
                subtitle: const Text(
                  'Solo para OCR/ASR en servidor (necesario en PWA). Se procesa '
                  'con TTL corto (≤ 15 min) y se borra sin persistencia.',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStep3RecoveryAndControl(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Recuperación y control total',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Porque ni MedNexo ni el servidor tienen tus claves de descifrado, '
          'la custodia de tus respaldos depende solo de ti.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const AppInlineBanner(
          tone: AppBannerTone.warning,
          title: 'Sin backup o frase de recuperación la pérdida es irreversible',
          message:
              'Si pierdes el dispositivo sin un backup cifrado (.mnx) ni nube '
              'ZK, o si olvidas tu contraseña y tu frase de 24 palabras, nadie '
              'podrá recuperar tus notas.',
        ),
        const SizedBox(height: AppSpacing.md),
        const AppSectionCard(
          padding: EdgeInsets.zero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.key_outlined),
                title: Text('Frase de recuperación de 24 palabras'),
                subtitle: Text(
                  'Guárdala fuera de línea (papel o gestor seguro). Nunca se '
                  'envía al servidor ni se incluye dentro de un archivo .mnx.',
                ),
              ),
              Divider(),
              ListTile(
                leading: Icon(Icons.delete_forever_outlined),
                title: Text('Control y borrado total'),
                subtitle: Text(
                  'En Ajustes puedes exportar backups cifrados .mnx, revocar '
                  'consentimientos o ejecutar borrado irreversible.',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        AppSectionCard(
          padding: EdgeInsets.zero,
          child: CheckboxListTile(
            key: const ValueKey('onboarding_ack_checkbox'),
            value: _acknowledgedIrreversibleLoss,
            onChanged: (v) =>
                setState(() => _acknowledgedIrreversibleLoss = v ?? false),
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text(
              'Entiendo dónde viven mis datos y que sin backup .mnx ni frase '
              'de recuperación de 24 palabras la pérdida es irreversible.',
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          children: [
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.privacySettings),
              icon: const Icon(Icons.policy_outlined, size: 18),
              label: const Text('Ver ajustes de privacidad'),
            ),
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(context).pushNamed(AppRoutes.storageSettings),
              icon: const Icon(Icons.storage_outlined, size: 18),
              label: const Text('Gestionar datos y backup .mnx'),
            ),
          ],
        ),
      ],
    );
  }
}
