import 'package:flutter/material.dart';

import '../../ai/dlc/dlc_manager.dart';
import '../../ai/rag/offline_rag_engine.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';

/// Pantalla de gestión del paquete DLC de IA local (Modo Pro offline, #57).
///
/// Permite descargar, verificar (SHA-256 + Ed25519), activar/desactivar el
/// Modo Pro (mapeo semántico + vocabulario del médico + CIE-10 + historial
/// relacionado + RAG clínico con citas) y probar el RAG directamente en vivo.
class AiProDlcScreen extends StatefulWidget {
  const AiProDlcScreen({super.key});

  @override
  State<AiProDlcScreen> createState() => _AiProDlcScreenState();
}

class _AiProDlcScreenState extends State<AiProDlcScreen> {
  final _ragQueryController = TextEditingController();
  ClinicalRagAnswer? _testAnswer;
  bool _runningRagTest = false;
  bool _fetchedCatalog = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_fetchedCatalog) {
      _fetchedCatalog = true;
      final dlc = DlcScope.maybeOf(context);
      if (dlc != null && dlc.isSupported && !dlc.isBusy && dlc.catalog == null) {
        dlc.refreshCatalog();
      }
    }
  }

  @override
  void dispose() {
    _ragQueryController.dispose();
    super.dispose();
  }

  String _formatMb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  Future<void> _runRagTest(OfflineRagEngine engine) async {
    final query = _ragQueryController.text.trim();
    if (query.isEmpty || _runningRagTest) return;
    setState(() {
      _runningRagTest = true;
      _testAnswer = null;
    });
    try {
      final answer = await engine.queryClinicalRag(query);
      if (!mounted) return;
      setState(() {
        _testAnswer = answer;
        _runningRagTest = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testAnswer = ClinicalRagAnswer(
          query: query,
          abstained: true,
          citations: const [],
          latencyMs: 0,
          abstentionReason: 'Error al consultar el RAG local: $e',
        );
        _runningRagTest = false;
      });
    }
  }

  Future<void> _confirmUninstall(
    DlcManager dlc,
    OfflineRagEngine? engine,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Eliminar paquete IA local'),
        content: const Text(
          'Se borrarán el modelo neuronal y la base clínica descargada del dispositivo. '
          'Podrás seguir usando MedNexo en Modo Lite (heurístico) o volver a descargarlo después.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await engine?.unload();
    await dlc.uninstall();
    if (mounted) {
      setState(() => _testAnswer = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dlc = DlcScope.maybeOf(context);
    final ragEngine = RagEngineScope.maybeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (dlc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('IA Local (Modo Pro)')),
        body: const AppErrorState(
          title: 'Gestor DLC no inicializado',
          message: 'Reinicia la aplicación para habilitar la gestión de modelos locales.',
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('IA Local (Modo Pro)')),
      body: ListenableBuilder(
        listenable: dlc,
        builder: (context, _) {
          if (!dlc.isSupported) {
            return const Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: AppInlineBanner(
                tone: AppBannerTone.info,
                icon: Icons.info_outline,
                message:
                    'La descarga del paquete IA offline está disponible en Android e iOS. '
                    'En navegador web se mantiene el Modo Lite heurístico.',
              ),
            );
          }

          final totalBytes = dlc.totalBytes > 0
              ? dlc.totalBytes
              : (dlc.catalog?.totalBytes ?? 173548732);
          final sizeLabel = '${_formatMb(totalBytes)} MB';

          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppSpacing.contentMaxWidth,
              ),
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.md),
                children: [
                  // --- Tarjeta de estado actual ---
                  AppSectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              dlc.isProActive
                                  ? Icons.auto_awesome
                                  : Icons.bolt_outlined,
                              color: dlc.isProActive
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    dlc.isProActive
                                        ? 'Modo Pro local activo'
                                        : dlc.isInstalled
                                            ? 'Paquete Pro instalado (en pausa)'
                                            : 'Modo Lite (heurístico)',
                                    style: theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    dlc.isProActive
                                        ? 'Embeddings e5-small + RAG clínico v${dlc.installedPaths?.version ?? '0.1.0'} · 100 % offline'
                                        : 'Mapeo determinista instantáneo sin modelos descargados.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Chip(
                              label: Text(dlc.isProActive ? 'PRO' : 'LITE'),
                              backgroundColor: dlc.isProActive
                                  ? scheme.primaryContainer
                                  : scheme.surfaceContainerHighest,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.md),
                        if (dlc.isBusy) ...[
                          Text(
                            dlc.currentStepLabel ?? 'Preparando descarga...',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          LinearProgressIndicator(
                            value: dlc.status == DlcStatus.downloading &&
                                    dlc.totalBytes > 0
                                ? dlc.progress
                                : null,
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                dlc.totalBytes > 0
                                    ? '${_formatMb(dlc.bytesDownloaded)} / ${_formatMb(dlc.totalBytes)} MB '
                                        '(${(dlc.progress * 100).toStringAsFixed(0)} %)'
                                    : 'Conectando...',
                                style: theme.textTheme.bodySmall,
                              ),
                              TextButton.icon(
                                key: const ValueKey('dlc_cancel_button'),
                                onPressed: dlc.cancelDownload,
                                icon: const Icon(Icons.close, size: 18),
                                label: const Text('Cancelar'),
                              ),
                            ],
                          ),
                        ] else if (!dlc.isInstalled) ...[
                          FilledButton.icon(
                            key: const ValueKey('dlc_download_button'),
                            onPressed: () => dlc.downloadAndInstall(),
                            icon: const Icon(Icons.download_rounded),
                            label: Text(
                              'Descargar IA Local (Modo Pro · $sizeLabel)',
                            ),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            'Se descarga desde el servidor de MedNexo con verificación '
                            'SHA-256 + firma Ed25519. Si se corta, continúa desde donde quedó.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ] else ...[
                          SwitchListTile(
                            key: const ValueKey('dlc_pro_mode_switch'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Usar IA Local (Modo Pro)'),
                            subtitle: const Text(
                              'Desactívalo si deseas comparar con el mapeo heurístico (Modo Lite).',
                            ),
                            value: dlc.proModeEnabled,
                            onChanged: (v) => dlc.setProModeEnabled(v),
                          ),
                          const Divider(),
                          Row(
                            children: [
                              Icon(
                                Icons.verified_user_outlined,
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'Firma Ed25519 verificada · '
                                  '${_formatMb(dlc.installedDiskBytes)} MB en disco · '
                                  '${ragEngine?.vocabularyStore.totalExamples ?? 0} ejemplos de vocabulario',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          OutlinedButton.icon(
                            key: const ValueKey('dlc_uninstall_button'),
                            onPressed: () => _confirmUninstall(dlc, ragEngine),
                            icon: Icon(Icons.delete_outline, color: scheme.error),
                            label: Text(
                              'Eliminar paquete descargado',
                              style: TextStyle(color: scheme.error),
                            ),
                          ),
                        ],
                        if (dlc.error != null) ...[
                          const SizedBox(height: AppSpacing.sm),
                          AppInlineBanner(
                            tone: AppBannerTone.error,
                            message: dlc.error!,
                          ),
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: AppSpacing.md),

                  // --- Qué incluye el Modo Pro ---
                  const AppSectionHeader(title: 'Capacidades habilitadas en Modo Pro'),
                  const AppSectionCard(
                    child: Column(
                      children: [
                        _CapabilityRow(
                          icon: Icons.auto_fix_high_outlined,
                          title: 'Mapeo semántico de fotos y dictado',
                          subtitle:
                              'Ubica párrafos libres sin encabezados en tu plantilla y aprende de tus correcciones.',
                        ),
                        Divider(),
                        _CapabilityRow(
                          icon: Icons.medical_information_outlined,
                          title: 'Sugerencias de códigos CIE-10',
                          subtitle:
                              '14 503 términos en español offline filtrando negaciones ("niega", "sin antecedentes").',
                        ),
                        Divider(),
                        _CapabilityRow(
                          icon: Icons.history_edu_outlined,
                          title: 'Relación entre historias del paciente',
                          subtitle:
                              'Encuentra notas previas clínicamente similares del mismo paciente sin salir del teléfono.',
                        ),
                        Divider(),
                        _CapabilityRow(
                          icon: Icons.menu_book_outlined,
                          title: 'Consulta RAG de guías clínicas',
                          subtitle:
                              'Búsqueda híbrida (e5-small + FTS5) con citas de página y abstención estricta.',
                        ),
                      ],
                    ),
                  ),

                  // --- Prueba rápida en vivo del RAG offline ---
                  if (dlc.isProActive && ragEngine != null) ...[
                    const SizedBox(height: AppSpacing.md),
                    const AppSectionHeader(title: 'Probar RAG clínico offline'),
                    AppSectionCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            key: const ValueKey('dlc_rag_test_field'),
                            controller: _ragQueryController,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => _runRagTest(ragEngine),
                            decoration: const InputDecoration(
                              hintText:
                                  'Ej.: tratamiento empírico neumonía adquirida en la comunidad',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          FilledButton.tonalIcon(
                            key: const ValueKey('dlc_rag_test_button'),
                            onPressed: _runningRagTest
                                ? null
                                : () => _runRagTest(ragEngine),
                            icon: _runningRagTest
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.search),
                            label: Text(
                              _runningRagTest
                                  ? 'Consultando modelo local...'
                                  : 'Consultar guías offline',
                            ),
                          ),
                          if (_testAnswer != null) ...[
                            const SizedBox(height: AppSpacing.md),
                            if (_testAnswer!.abstained)
                              AppInlineBanner(
                                tone: AppBannerTone.warning,
                                icon: Icons.shield_outlined,
                                message: _testAnswer!.abstentionReason ??
                                    'Sin evidencia suficiente en el corpus local.',
                              )
                            else
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    '${_testAnswer!.citations.length} cita(s) · '
                                    '${_testAnswer!.latencyMs.toStringAsFixed(0)} ms offline',
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      color: scheme.primary,
                                    ),
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                  for (final c in _testAnswer!.citations.take(3))
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 8),
                                      child: Container(
                                        padding: const EdgeInsets.all(10),
                                        decoration: BoxDecoration(
                                          color: scheme.surfaceContainerLow,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${c.sourceFile} · ${c.pageLabel} '
                                              '(sim ${(c.cosine * 100).toStringAsFixed(0)} %)',
                                              style: theme.textTheme.labelMedium
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (c.section.isNotEmpty)
                                              Text(
                                                c.section,
                                                style: theme
                                                    .textTheme.labelSmall
                                                    ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                              ),
                                            const SizedBox(height: 4),
                                            Text(
                                              c.summary.isNotEmpty
                                                  ? c.summary
                                                  : c.text,
                                              maxLines: 5,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CapabilityRow extends StatelessWidget {
  const _CapabilityRow({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(title, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
    );
  }
}
