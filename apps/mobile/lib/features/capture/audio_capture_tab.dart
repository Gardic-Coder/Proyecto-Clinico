import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../ai/asr_policy.dart';
import '../../ai/local_asr_service.dart';
import '../../api/models.dart';
import '../../platform/platform_info.dart';
import '../../platform/storage/temp_file_cleaner.dart';
import '../../app/state/app_scope.dart';
import 'capture_controller.dart';
import 'capture_mode.dart';
import 'widgets/result_card.dart';
import 'widgets/status_banner.dart';

class AudioCaptureTab extends StatefulWidget {
  const AudioCaptureTab({
    super.key,
    required this.onOpenSettings,
  });

  final VoidCallback onOpenSettings;

  @override
  State<AudioCaptureTab> createState() => _AudioCaptureTabState();
}

class _AudioCaptureTabState extends State<AudioCaptureTab> {
  static const List<String> _audioExtensions = [
    'wav',
    'mp3',
    'm4a',
    'mp4',
    'ogg',
    'oga',
    'opus',
    'webm',
    'flac',
    'aac',
  ];

  AudioRecorder? _recorder;
  final _controller = CaptureController();

  AudioRecorder _ensureRecorder() => _recorder ??= AudioRecorder();

  bool _recording = false;
  String? _audioPath;
  String? _audioFilename;
  bool _audioOwnedTemp = false;
  Duration _elapsed = Duration.zero;
  Timer? _ticker;
  TempFileCleaner? _tempCleaner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.initShowOriginals(
      AiSettingsScope.of(context).showOriginalsByDefault,
    );
    final cleaner = TempFileCleanerScope.maybeOf(context);
    if (_tempCleaner != cleaner) {
      _tempCleaner?.unregisterEphemeralBufferCleaner(_controller.clearResult);
      _tempCleaner = cleaner;
      _tempCleaner?.registerEphemeralBufferCleaner(_controller.clearResult);
    }
  }

  Future<void> _deleteOwnedAudio(String? path, {required bool owned}) async {
    if (!owned || path == null || path.isEmpty) return;
    final cleaner = _tempCleaner;
    if (cleaner != null) {
      await cleaner.deleteTempFile(path);
      return;
    }
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _tempCleaner?.unregisterEphemeralBufferCleaner(_controller.clearResult);
    unawaited(_deleteOwnedAudio(_audioPath, owned: _audioOwnedTemp));
    if (_recorder != null) {
      unawaited(_recorder!.dispose());
    }
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickAudioFile() async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: _audioExtensions,
      );
      if (files.isEmpty) return;
      final picked = files.first;
      if (picked.path == null) {
        _controller.setError('No se pudo acceder al archivo seleccionado');
        return;
      }
      if (!mounted) return;
      unawaited(_deleteOwnedAudio(_audioPath, owned: _audioOwnedTemp));
      setState(() {
        _audioPath = picked.path;
        _audioFilename = picked.name;
        _audioOwnedTemp = false;
      });
      _controller.setError(null);
    } catch (e) {
      if (mounted) {
        _controller.setError('No se pudo seleccionar el audio: $e');
      }
    }
  }

  Future<void> _toggleRecording() async {
    final recorder = _ensureRecorder();
    if (_recording) {
      final path = await recorder.stop();
      _ticker?.cancel();
      if (!mounted) return;
      setState(() {
        _recording = false;
        _audioPath = path;
        _audioFilename = 'consulta.wav';
        _audioOwnedTemp = path != null;
      });
      return;
    }

    if (!await recorder.hasPermission()) {
      _controller.setError('Permiso de micrófono denegado');
      return;
    }

    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/mednexo-${DateTime.now().millisecondsSinceEpoch}.wav';
    await recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: path,
    );
    if (!mounted) return;
    setState(() {
      _recording = true;
      _audioPath = null;
      _audioFilename = null;
      _elapsed = Duration.zero;
    });
    _controller.setError(null);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _elapsed += const Duration(seconds: 1));
      }
    });
  }

  Future<void> _submitAudio() async {
    final path = _audioPath;
    if (path == null) return;
    final ownedTemp = _audioOwnedTemp;
    final filename = _audioFilename ?? 'consulta.wav';
    final ai = AiSettingsScope.of(context);
    final api = SessionScope.of(context).api;

    var modelDownloaded = false;
    if (ai.useLocalAsr && !isWebPlatform) {
      try {
        modelDownloaded = await LocalAsrService.isDownloaded(ai.localModel);
      } catch (_) {
        modelDownloaded = false;
      }
    }
    final plan = AsrPolicy.resolve(
      localRequested: ai.useLocalAsr,
      localSupported: !isWebPlatform,
      modelDownloaded: modelDownloaded,
      serverAvailable: true,
    );
    final reason = AsrPolicy.fallbackReason(
      localRequested: ai.useLocalAsr,
      localSupported: !isWebPlatform,
      modelDownloaded: modelDownloaded,
    );
    if (reason != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(reason)));
    }

    try {
      switch (plan) {
        case AsrPlan.localWhisper:
          await _controller.submitAudioLocal(
            path: path,
            model: ai.localModel,
            defaultOriginals: ai.showOriginalsByDefault,
          );
        case AsrPlan.server:
          await _controller.submitRemote(
            api: api,
            kind: CaptureMode.audio.apiKind,
            file: File(path),
            filename: filename,
            defaultOriginals: ai.showOriginalsByDefault,
          );
        case AsrPlan.nativeDictation:
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Usa el micrófono del teclado para dictar en la nota.',
                ),
              ),
            );
          }
      }
    } finally {
      await _deleteOwnedAudio(path, owned: ownedTemp);
      if (mounted) {
        setState(() {
          _audioPath = null;
          _audioFilename = null;
          _audioOwnedTemp = false;
        });
      }
    }
  }

  Future<void> _validateWithServerDeid() async {
    final api = SessionScope.of(context).api;
    await _controller.validateWithServerDeid(api: api);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ai = AiSettingsScope.of(context);
    final mm = _elapsed.inMinutes.toString().padLeft(2, '0');
    final ss = (_elapsed.inSeconds % 60).toString().padLeft(2, '0');

    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final job = _controller.job;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    CaptureMode.audio.label,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                ActionChip(
                  avatar: Icon(
                    ai.useLocalAsr ? Icons.smartphone : Icons.cloud_outlined,
                    size: 16,
                  ),
                  label: Text(
                    ai.useLocalAsr
                        ? 'Local (${ai.localModel.id})'
                        : 'Servidor',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: widget.onOpenSettings,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Graba la consulta o sube un archivo de audio (local o servidor).',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _controller.busy ? null : _toggleRecording,
              icon: Icon(_recording ? Icons.stop : Icons.mic),
              label: Text(_recording ? 'Detener ($mm:$ss)' : 'Grabar audio'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                backgroundColor: _recording ? theme.colorScheme.error : null,
                foregroundColor: _recording ? theme.colorScheme.onError : null,
              ),
            ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: (_controller.busy || _recording) ? null : _pickAudioFile,
              icon: const Icon(Icons.audio_file_outlined),
              label: const Text('Subir archivo de audio'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
            if (_audioPath != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.audiotrack, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _audioFilename ?? 'Audio listo para enviar',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton(
                    onPressed: _controller.busy
                        ? null
                        : () {
                            final oldPath = _audioPath;
                            final wasOwned = _audioOwnedTemp;
                            setState(() {
                              _audioPath = null;
                              _audioFilename = null;
                              _audioOwnedTemp = false;
                            });
                            unawaited(
                              _deleteOwnedAudio(oldPath, owned: wasOwned),
                            );
                          },
                    child: const Text('Descartar'),
                  ),
                ],
              ),
              FilledButton.tonalIcon(
                onPressed: _controller.busy ? null : _submitAudio,
                icon: const Icon(Icons.transcribe_outlined),
                label: Text(
                  ai.useLocalAsr
                      ? 'Transcribir localmente'
                      : 'Transcribir en servidor',
                ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                ),
              ),
            ],
            if (_controller.stage != null) ...[
              const SizedBox(height: 20),
              Row(
                children: [
                  const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(_controller.stage!)),
                ],
              ),
            ],
            if (_controller.error != null) ...[
              const SizedBox(height: 18),
              StatusBanner(
                icon: Icons.error_outline,
                text: _controller.error!,
                color: theme.colorScheme.errorContainer,
                onColor: theme.colorScheme.onErrorContainer,
              ),
            ],
            if (job != null && job.result != null) ...[
              const SizedBox(height: 20),
              CaptureResultCard(
                job: job,
                showOriginals: _controller.showOriginals,
                isLocalResult: _controller.isLocalResult,
                checkingServerDeid: _controller.checkingServerDeid,
                onValidateServerDeid:
                    _controller.isLocalResult ? _validateWithServerDeid : null,
                onToggleOriginals:
                    job.hasMapping ? _controller.setShowOriginals : null,
              ),
            ],
            if (job != null &&
                job.status == JobStatus.done &&
                job.result == null)
              const Padding(
                padding: EdgeInsets.only(top: 20),
                child: Text('El trabajo terminó sin resultado.'),
              ),
          ],
        );
      },
    );
  }
}
