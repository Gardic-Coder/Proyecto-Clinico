import 'package:flutter/material.dart';

import '../../ai/local_asr_service.dart';
import '../../api/api_client.dart';
import '../../api/models.dart';
import '../../app/state/app_scope.dart';
import '../../design_system/design_system.dart';
import '../../platform/platform_info.dart';

class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  final Map<LocalWhisperModel, bool> _downloaded = {};
  LocalWhisperModel? _downloadingModel;
  double _downloadProgress = 0;
  String? _downloadStatus;
  String? _downloadError;

  ServerCapabilities? _caps;
  bool _loadingCaps = false;
  String? _capsError;

  @override
  void initState() {
    super.initState();
    if (!isWebPlatform) {
      _refreshModels();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshCapabilities());
  }

  Future<void> _refreshModels() async {
    for (final m in LocalWhisperModel.values) {
      try {
        final ok = await LocalAsrService.isDownloaded(m);
        if (mounted) {
          setState(() => _downloaded[m] = ok);
        }
      } catch (_) {
        if (mounted) {
          setState(() => _downloaded[m] = false);
        }
      }
    }
  }

  Future<void> _refreshCapabilities() async {
    if (!mounted) return;
    setState(() {
      _loadingCaps = true;
      _capsError = null;
    });
    final api = SessionScope.of(context).api;
    try {
      final caps = await api.capabilities();
      if (mounted) setState(() => _caps = caps);
    } on ApiException catch (e) {
      if (mounted) setState(() => _capsError = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _capsError = 'Error al consultar servidor: $e');
      }
    } finally {
      if (mounted) setState(() => _loadingCaps = false);
    }
  }

  Future<void> _download(LocalWhisperModel model) async {
    setState(() {
      _downloadingModel = model;
      _downloadProgress = 0;
      _downloadStatus = 'Iniciando descarga…';
      _downloadError = null;
    });
    try {
      await LocalAsrService.downloadModel(
        model,
        onProgress: (p, status) {
          if (mounted) {
            setState(() {
              _downloadProgress = p;
              _downloadStatus = status;
            });
          }
        },
      );
      await _refreshModels();
      if (mounted) {
        final ai = AiSettingsScope.of(context);
        await ai.setLocalModel(model);
        await ai.setUseLocalAsr(true);
      }
    } catch (e) {
      if (mounted) setState(() => _downloadError = 'Descarga fallida: $e');
    } finally {
      if (mounted) {
        setState(() {
          _downloadingModel = null;
          _downloadStatus = null;
        });
      }
    }
  }

  Future<void> _delete(LocalWhisperModel model) async {
    await LocalAsrService.deleteModel(model);
    await _refreshModels();
    if (!mounted) return;
    final ai = AiSettingsScope.of(context);
    if (ai.localModel == model && ai.useLocalAsr) {
      await ai.setUseLocalAsr(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ai = AiSettingsScope.of(context);
    final session = SessionScope.of(context);
    final busyDownloading = _downloadingModel != null;

    return Scaffold(
      appBar: AppBar(title: const Text('Configuración de IA')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.dns_outlined, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Módulos del servidor',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Actualizar',
                        icon: _loadingCaps
                            ? const SizedBox(
                                height: 18,
                                width: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh),
                        onPressed: _loadingCaps ? null : _refreshCapabilities,
                      ),
                    ],
                  ),
                  Text(
                    session.serverUrl,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (_capsError != null)
                    Text(
                      _capsError!,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontSize: 13,
                      ),
                    )
                  else if (_caps != null)
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _StatusChip(label: 'OCR', state: _caps!.ocr),
                        _StatusChip(label: 'ASR', state: _caps!.asr),
                        _StatusChip(label: 'DeID', state: _caps!.deid),
                      ],
                    )
                  else
                    const Text('Consultando estado…'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.keyboard_voice_outlined),
              title: const Text('Dictado por voz del teclado'),
              subtitle: const Text(
                'Siempre disponible en Android, iOS y navegador. Usa el '
                'micrófono del teclado en cualquier campo; no descarga '
                'modelos ni activa el ASR local.',
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  value: ai.useLocalAsr,
                  onChanged: busyDownloading || isWebPlatform
                      ? null
                      : (v) async {
                          if (v && !(_downloaded[ai.localModel] ?? false)) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Descarga primero ${ai.localModel.label} abajo para usar ASR local.',
                                ),
                              ),
                            );
                            return;
                          }
                          await ai.setUseLocalAsr(v);
                        },
                  title: const Text('Audio a texto local (en el teléfono)'),
                  subtitle: Text(
                    isWebPlatform
                        ? 'No disponible en web: usa el dictado del teclado o '
                              'el ASR del servidor (#255).'
                        : ai.useLocalAsr
                        ? 'Activo: transcribe con ${ai.localModel.label} '
                              'sin usar el servidor.'
                        : 'Desactivado: usa el dictado del teclado o el '
                              'ASR del servidor.',
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  value: ai.showOriginalsByDefault,
                  onChanged: (v) => ai.setShowOriginalsByDefault(v),
                  title: const Text('Mostrar texto íntegro por defecto'),
                  subtitle: const Text(
                    'Puedes alternar a vista anonimizada en cada resultado para validar el DeID.',
                  ),
                ),
              ],
            ),
          ),
          if (!isWebPlatform) ...[
            const SizedBox(height: 16),
            Text(
              'Modelos Whisper locales (ONNX int8)',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Se descargan una sola vez en el teléfono. Puedes usar cualquier audio grabado o archivo (mp3/m4a/ogg/wav).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            if (_downloadError != null) ...[
              Text(
                _downloadError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              const SizedBox(height: 8),
            ],
            for (final model in LocalWhisperModel.values) ...[
              _ModelCard(
                model: model,
                selected: ai.localModel == model,
                downloaded: _downloaded[model] ?? false,
                downloading: _downloadingModel == model,
                progress: _downloadProgress,
                statusText: _downloadStatus,
                disableActions: busyDownloading,
                onSelect: () async {
                  await ai.setLocalModel(model);
                  if (!(_downloaded[model] ?? false) && ai.useLocalAsr) {
                    await ai.setUseLocalAsr(false);
                  }
                },
                onDownload: () => _download(model),
                onDelete: () => _delete(model),
              ),
              const SizedBox(height: 10),
            ],
          ] else
            const AppInlineBanner(
              tone: AppBannerTone.info,
              message:
                  'En la PWA no se descargan modelos ASR. El dictado del '
                  'teclado funciona en el navegador; la transcripción de '
                  'audios llegará con el ASR server-side (#255).',
            ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.state});

  final String label;
  final ModuleState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = MedNexoSemanticColors.of(context);
    final (IconData icon, Color color, String text) = !state.enabled
        ? (
            Icons.pause_circle_outline,
            scheme.onSurfaceVariant,
            '$label: apagado',
          )
        : state.healthy
            ? (Icons.check_circle_outline, semantic.success, '$label: activo')
            : (
                Icons.error_outline,
                semantic.warning,
                '$label: sin respuesta',
              );
    return Chip(
      avatar: Icon(icon, size: 18, color: color),
      label: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(color: color),
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _ModelCard extends StatelessWidget {
  const _ModelCard({
    required this.model,
    required this.selected,
    required this.downloaded,
    required this.downloading,
    required this.progress,
    required this.statusText,
    required this.disableActions,
    required this.onSelect,
    required this.onDownload,
    required this.onDelete,
  });

  final LocalWhisperModel model;
  final bool selected;
  final bool downloaded;
  final bool downloading;
  final double progress;
  final String? statusText;
  final bool disableActions;
  final VoidCallback onSelect;
  final VoidCallback onDownload;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: selected
            ? BorderSide(color: theme.colorScheme.primary, width: 1.5)
            : BorderSide.none,
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected ? theme.colorScheme.primary : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: disableActions ? null : onSelect,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${model.label} · ${model.approxSize}',
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          model.description,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (downloading) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(value: progress > 0 ? progress : null),
              if (statusText != null) ...[
                const SizedBox(height: 4),
                Text(statusText!, style: theme.textTheme.bodySmall),
              ],
            ] else ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Chip(
                    label: Text(downloaded ? 'Descargado' : 'No descargado'),
                    avatar: Icon(
                      downloaded ? Icons.check_circle : Icons.cloud_download,
                      size: 16,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                  const Spacer(),
                  if (downloaded) ...[
                    if (!selected)
                      TextButton(
                        onPressed: disableActions ? null : onSelect,
                        child: const Text('Usar'),
                      ),
                    TextButton.icon(
                      onPressed: disableActions ? null : onDelete,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Borrar'),
                    ),
                  ] else
                    FilledButton.tonalIcon(
                      onPressed: disableActions ? null : onDownload,
                      icon: const Icon(Icons.download, size: 18),
                      label: const Text('Descargar'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
